#if DEBUG
import Foundation
import PlaneyCore
import SwiftData

/// Datos ficticios en memoria para ver la app sin cuentas ni claves. Argumentos: `-demo YES [-tab map] [-open YES]`.
@MainActor
enum Demo {
    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: "demo") }

    static func flightToOpen(_ p: UserProfile) -> Flight? {
        UserDefaults.standard.bool(forKey: "open") ? p.allFlights.filter { !$0.isPast }.min { $0.bestDeparture < $1.bestDeparture } : nil
    }

    static func container() -> ModelContainer {
        let schema = Schema([UserProfile.self, Flight.self, BoardingPass.self, FlightConnection.self, ProcessedMail.self])
        let c = try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        seed(c.mainContext)
        return c
    }

    private static func seed(_ context: ModelContext) {
        let p = UserProfile(name: "Ana Ejemplo", homeAirport: "MAD")
        context.insert(p)
        let now = Date.now

        func add(_ n: String, _ from: String, _ to: String, _ dep: Date, _ hours: Double) -> Flight {
            let zone = AirportDatabase.shared[from]!.timeZone
            return FlightStore.upsert([FlightDraft(number: FlightNumber(n)!, from: from, to: to, day: LocalDate(dep, in: zone), departure: dep,
                                                   arrival: dep.addingTimeInterval(hours * 3600), confirmation: "K7PL2M", passenger: "Ana Ejemplo", source: .manual)], into: p, context: context)[0]
        }
        let first = add("IB3166", "MAD", "LHR", now.addingTimeInterval(-3600), 2.5)
        first.seat = "4F"
        first.snapshotAt = now
        first.snapshot = FlightStatusSnapshot(
            number: "IB 3166", phase: .enRoute,
            departure: .init(airport: "MAD", scheduled: first.departure, estimated: first.departure?.addingTimeInterval(1200), terminal: "4", gate: "S24"),
            arrival: .init(airport: "LHR", scheduled: first.arrival, estimated: first.arrival?.addingTimeInterval(900), terminal: "5", baggageBelt: "7"),
            aircraftModel: "Airbus A320neo", registration: "EC-XXX", updated: now)
        let day = LocalDate(now, in: .gmt), julian = Int(day.date(in: .gmt).timeIntervalSince(LocalDate(year: day.year, month: 1, day: 1)!.date(in: .gmt)) / 86_400) + 1
        let code = "M1EJEMPLO/ANA         EK7PL2M MADLHRIB 3166 \(String(format: "%03d", julian))Y004F0025 100"
        if let data = BoardingPassParser.parse(code, reference: now) {
            let pass = BoardingPass(payload: code, format: .aztec, passenger: data.passenger, seat: "4F", sequence: "25", original: nil, originalName: nil)
            context.insert(pass)
            pass.flight = first
        }
        let second = add("BA117", "LHR", "JFK", now.addingTimeInterval(3.2 * 3600), 8)
        context.insert(FlightConnection(first: first, second: second, mode: .protected, profile: p))
        for (i, r) in [("IB3167", "LHR", "MAD", 2.4), ("TP1024", "LIS", "MAD", 1.3), ("TP1025", "MAD", "LIS", 1.3), ("IB6251", "MAD", "JFK", 8.2),
                       ("IB6252", "JFK", "MAD", 7.1), ("VY1002", "MAD", "BCN", 1.2), ("TP1027", "MAD", "LIS", 1.3), ("JL042", "LHR", "HND", 13.5)].enumerated() {
            _ = add(r.0, r.1, r.2, now.addingTimeInterval(Double(-(i + 1) * 23) * 86_400), r.3)
        }
        let doubtful = add("FR2674", "OPO", "MAD", now.addingTimeInterval(20 * 86_400), 1.2)
        doubtful.needsReview = true
        try? context.save()
    }
}
#endif
