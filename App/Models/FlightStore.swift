import Foundation
import PlaneyCore
import SwiftData

@MainActor
enum FlightStore {
    static func makeContainer() -> ModelContainer {
        let schema = Schema([UserProfile.self, Flight.self, BoardingPass.self, FlightConnection.self, ProcessedMail.self])
        // Con iCloud, el perfil y los vuelos viajan entre tus dispositivos. Si no está disponible, todo sigue en local.
        if let synced = try? ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)) { return synced }
        do { return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .none)) }
        catch { fatalError("No se puede abrir la base de datos: \(error)") }
    }

    /// Guarda o funde vuelos detectados. Devuelve los vuelos afectados en el mismo orden.
    @discardableResult
    static func upsert(_ drafts: [FlightDraft], into profile: UserProfile, context: ModelContext) -> [Flight] {
        var index = Dictionary((profile.flights ?? []).map { ($0.draft.key, $0) }, uniquingKeysWith: { a, _ in a })
        return drafts.map { d in
            // Un correo con otro pasajero (la reserva de un familiar, por ejemplo) no entra sin preguntar.
            let foreign = d.source != .manual && !NameMatch.plausible(d.passenger ?? "", profile: profile.name)
            let review = d.needsReview || foreign
            if let existing = index[d.key] {
                existing.absorb(d, needsReview: review)
                if d.source == .manual { existing.dismissed = false }
                return existing
            }
            let flight = Flight(draft: d, profile: profile, needsReview: review)
            context.insert(flight)
            index[d.key] = flight
            return flight
        }
    }

    static func attach(_ scan: ScannedPass, to profile: UserProfile, context: ModelContext) -> [Flight] {
        let flights = upsert(scan.data.drafts, into: profile, context: context)
        for (flight, leg) in zip(flights, scan.data.legs) where !(flight.passes ?? []).contains(where: { $0.payload == scan.data.raw }) {
            let pass = BoardingPass(payload: scan.data.raw, format: scan.format, passenger: scan.data.passenger, seat: leg.seat,
                                    sequence: leg.sequence, original: scan.original, originalName: scan.originalName)
            context.insert(pass)
            pass.flight = flight
        }
        return flights
    }

    static func dismiss(_ flight: Flight, context: ModelContext) {
        flight.dismissed = true
        try? context.save()
    }

    static func delete(_ flight: Flight, context: ModelContext) {
        for c in flight.profile?.links ?? [] where c.firstID == flight.id || c.secondID == flight.id { context.delete(c) }
        let id = flight.id
        context.delete(flight)
        try? context.save()
        Task { await PushBackend.shared.untrack(id) }
    }

    /// Siguiente vuelo que encaja como conexión y aún no está enlazado.
    static func suggestedConnection(for flight: Flight, in profile: UserProfile) -> Flight? {
        guard !profile.links.contains(where: { $0.firstID == flight.id }), let at = flight.destination else { return nil }
        return profile.allFlights
            .filter { $0.id != flight.id && !$0.needsReview && !$0.isCancelled && $0.to != flight.from }
            .filter { f in f.origin.map { ConnectionRisk.isPlausible(arrival: flight.bestArrival, at: at, departure: f.bestDeparture, from: $0) } ?? false }
            .min { $0.bestDeparture < $1.bestDeparture }
    }

    static func assess(_ link: FlightConnection, in profile: UserProfile) -> (first: Flight, second: Flight, result: ConnectionAssessment)? {
        guard let a = profile.allFlights.first(where: { $0.id == link.firstID }), let b = profile.allFlights.first(where: { $0.id == link.secondID }),
              let a0 = a.origin, let a1 = a.destination, let b0 = b.origin, let b1 = b.destination,
              let r = ConnectionRisk.assess(arrival: a.status.arrival, inboundFrom: a0, at: a1, departure: b.status.departure, from: b0, onwardTo: b1,
                                            mode: link.layoverMode, checkedBag: profile.checkedBag, extraMargin: Double(profile.connectionMargin) * 60)
        else { return nil }
        return (a, b, r)
    }
}
