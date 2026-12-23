import ActivityKit
import Foundation
import os
import PlaneyCore

@MainActor
enum LiveActivities {
    typealias Attributes = FlightActivityAttributes
    private static var observing = Set<String>()

    /// Escucha los tokens que el Worker necesita para iniciar y actualizar actividades con la app cerrada.
    static func startObserving() {
        Task {
            for await token in Activity<Attributes>.pushToStartTokenUpdates { await PushBackend.shared.register(startToken: token.hex) }
        }
        Task {
            for await activity in Activity<Attributes>.activityUpdates { observe(activity) }
        }
        Activity<Attributes>.activities.forEach(observe)
    }

    private static func observe(_ activity: Activity<Attributes>) {
        guard observing.insert(activity.id).inserted else { return }
        Task {
            for await token in activity.pushTokenUpdates { await PushBackend.shared.activity(activity.attributes.flightID, token: token.hex) }
        }
    }

    static func sync(_ flights: [Flight]) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { log.notice("Desactivadas en Ajustes"); return }
        for f in flights where f.timeKnown {
            let s = f.status, state = contentState(f)
            let running = Activity<Attributes>.activities.filter { $0.attributes.flightID == f.id.uuidString && ($0.activityState == .active || $0.activityState == .stale) }
            let content = ActivityContent(state: state, staleDate: .now.addingTimeInterval(2 * 3600))
            let over = s.phase == .cancelled || (s.phase == .landed && f.bestArrival.addingTimeInterval(45 * 60) < .now) || f.isPast
            if over {
                for a in running { await a.end(content, dismissalPolicy: .default) }
            } else if let first = running.first {
                await first.update(content)
                // El Worker y la app pueden haberla iniciado a la vez: queda una.
                for extra in running.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
            } else if f.bestDeparture.timeIntervalSinceNow < 4 * 3600, s.phase != .landed, let to = f.destination {
                let attributes = Attributes(flightID: f.id.uuidString, number: f.flightNumber.spaced, from: f.from, to: f.to, toCity: to.displayCity,
                                            fromZone: f.fromZone.identifier, toZone: f.toZone.identifier)
                start(attributes, content)
            }
        }
    }

    private static let log = Logger(subsystem: "planey", category: "actividades")

    private static func start(_ attributes: Attributes, _ content: ActivityContent<Attributes.ContentState>) {
        do { observe(try Activity.request(attributes: attributes, content: content, pushType: .token)) } catch {
            // Sin permiso de push sigue siendo útil: se actualiza al abrir la app.
            log.error("Con push: \(String(describing: error), privacy: .public)")
            do { _ = try Activity.request(attributes: attributes, content: content, pushType: nil) }
            catch { log.error("Sin push: \(String(describing: error), privacy: .public)") }
        }
    }

    static func end(_ id: UUID) async {
        for a in Activity<Attributes>.activities where a.attributes.flightID == id.uuidString { await a.end(nil, dismissalPolicy: .immediate) }
    }

    private static func contentState(_ f: Flight) -> Attributes.ContentState {
        let s = f.status
        return .init(phase: s.phase.rawValue, departure: f.bestDeparture.timeIntervalSince1970, arrival: f.bestArrival.timeIntervalSince1970,
                     departureDelay: s.departure.delayMinutes, arrivalDelay: s.arrival.delayMinutes, gate: s.departure.gate,
                     terminal: s.departure.terminal, arrivalTerminal: s.arrival.terminal, belt: s.arrival.baggageBelt)
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
