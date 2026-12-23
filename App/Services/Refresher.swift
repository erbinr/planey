import Foundation
import PlaneyCore
import SwiftData
import WidgetKit

/// Actualiza los vuelos cercanos respetando la cuota gratuita y propaga el resultado al widget, las actividades y el Worker.
@MainActor
@Observable
final class Refresher {
    static let shared = Refresher()
    private(set) var isRunning = false
    var error: String?

    func refresh(_ profile: UserProfile, context: ModelContext, force: Bool = false) async {
        guard !isRunning else { return }
        isRunning = true; error = nil
        defer { isRunning = false }
        let active = profile.allFlights.filter { !$0.needsReview && !$0.isPast }.sorted { $0.bestDeparture < $1.bestDeparture }
        for f in active where f.bestDeparture.timeIntervalSinceNow < 7 * 86_400 {
            await update(f, force: force)
            if error != nil { break }
        }
        try? context.save()
        await publish(active)
    }

    /// `force` (tirar para actualizar) acorta la espera a 5 min, pero no la elimina: la cuota es mensual.
    func update(_ f: Flight, force: Bool) async {
        guard AppSettings.isConfigured else { return }
        let s = f.status
        let policy = RefreshPolicy.interval(now: .now, departure: f.bestDeparture, arrival: f.bestArrival, phase: s.phase, hasBelt: s.arrival.baggageBelt != nil)
        guard let interval = force ? 300 : policy else { return }
        if let at = f.snapshotAt, Date.now.timeIntervalSince(at) < interval { return }
        do {
            let fresh = try await FlightData.status(f.flightNumber, on: f.day, from: f.from, to: f.to, maxAge: interval)
            f.snapshotAt = .now
            if let fresh { f.snapshot = fresh }
            await updateInbound(f)
        } catch { self.error = error.localizedDescription }
    }

    private func updateInbound(_ f: Flight) async {
        guard let s = f.snapshot, let reg = s.registration, !s.phase.isAirborne, !s.phase.isFinal,
              let dep = s.departure.scheduled, (0...(12 * 3600)).contains(dep.timeIntervalSinceNow) else { return }
        // Cuando el avión ya está en tu aeropuerto no hay nada más que vigilar.
        if f.inbound?.flight.phase == .landed { return }
        if let at = f.inboundAt, Date.now.timeIntervalSince(at) < (dep.timeIntervalSinceNow > 4 * 3600 ? 2 * 3600 : 40 * 60) { return }
        guard let rotation = try? await FlightData.rotation(registration: reg, on: f.day, maxAge: 1800) else { return }
        f.inboundRotation = rotation
        f.inboundAt = .now
    }

    private func publish(_ active: [Flight]) async {
        await LiveActivities.sync(active)
        let next = active.first { !$0.isCancelled && $0.timeKnown }
        NextFlightSummary.save(next.flatMap { f in
            f.destination.map { to in
                NextFlightSummary(number: f.flightNumber.spaced, from: f.from, to: f.to, toCity: to.displayCity, departure: f.bestDeparture, arrival: f.bestArrival,
                                  fromZone: f.fromZone.identifier, toZone: f.toZone.identifier, gate: f.status.departure.gate,
                                  terminal: f.status.departure.terminal, delay: f.status.departure.delayMinutes)
            }
        })
        WidgetCenter.shared.reloadAllTimelines()
        for f in active where f.timeKnown && !f.isCancelled && f.bestDeparture.timeIntervalSinceNow < 30 * 86_400 {
            await PushBackend.shared.track(.init(id: f.id, number: f.flightNumber.description, day: f.dayISO, from: f.from, to: f.to,
                                                 toCity: f.destination?.displayCity ?? f.to, fromZone: f.fromZone.identifier, toZone: f.toZone.identifier,
                                                 departure: f.bestDeparture.timeIntervalSince1970, arrival: f.bestArrival.timeIntervalSince1970))
        }
    }
}
