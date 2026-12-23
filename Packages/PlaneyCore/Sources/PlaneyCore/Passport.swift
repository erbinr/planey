import Foundation

/// Un vuelo ya realizado, con lo necesario para las estadísticas.
public struct FlownFlight: Hashable, Sendable {
    public let number: FlightNumber
    public let from: String, to: String
    public let day: LocalDate
    public let departure: Date?, arrival: Date?
    public init(number: FlightNumber, from: String, to: String, day: LocalDate, departure: Date?, arrival: Date?) {
        self.number = number; self.from = from; self.to = to; self.day = day; self.departure = departure; self.arrival = arrival
    }
}

public struct PassportSummary: Sendable {
    public struct Ranked: Hashable, Sendable, Identifiable {
        public let code: String, count: Int
        public var id: String { code }
    }
    public struct Leg: Hashable, Sendable { public let flight: FlownFlight, km: Double }

    public var flights = 0
    public var km = 0.0
    public var duration: TimeInterval = 0
    /// Vuelos cuya duración se ha estimado por distancia, para poder decirlo en pantalla.
    public var estimatedDurations = 0
    public var topDestinations: [Ranked] = []
    public var topAirlines: [Ranked] = []
    public var airports: Set<String> = []
    public var countries: Set<String> = []
    public var longest: Leg?
    public var shortest: Leg?
    public var byMonth = [Int](repeating: 0, count: 12)
    public var earthLaps: Double { km / 40_075 }

    /// `year == nil` resume todo el histórico. El aeropuerto de casa no cuenta como destino.
    public static func make(_ all: [FlownFlight], year: Int?, home: String?, airports db: AirportDatabase = .shared) -> PassportSummary {
        var s = PassportSummary(), destinations: [String: Int] = [:], airlines: [String: Int] = [:]
        for f in all where year == nil || f.day.year == year {
            s.flights += 1
            s.byMonth[f.day.month - 1] += 1
            airlines[f.number.carrier, default: 0] += 1
            if f.to != home { destinations[f.to, default: 0] += 1 }
            s.airports.formUnion([f.from, f.to])
            s.countries.formUnion([db[f.from]?.countryCode, db[f.to]?.countryCode].compactMap { $0 })
            let km = db.distanceKm(f.from, f.to)
            if let km {
                s.km += km
                if km > s.longest?.km ?? 0 { s.longest = Leg(flight: f, km: km) }
                if km < s.shortest?.km ?? .infinity { s.shortest = Leg(flight: f, km: km) }
            }
            if let a = f.departure, let b = f.arrival, b > a, b.timeIntervalSince(a) < 20 * 3600 {
                s.duration += b.timeIntervalSince(a)
            } else if let km {
                s.duration += FlightMath.estimatedDuration(km: km)
                s.estimatedDurations += 1
            }
        }
        s.topDestinations = rank(destinations)
        s.topAirlines = rank(airlines)
        return s
    }

    private static func rank(_ d: [String: Int]) -> [Ranked] {
        d.map { Ranked(code: $0.key, count: $0.value) }.sorted { ($1.count, $0.code) < ($0.count, $1.code) }
    }
}
