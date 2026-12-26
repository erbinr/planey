import Foundation

public enum FlightPhase: String, Codable, Sendable {
    case scheduled, checkIn, boarding, gateClosed, enRoute, landed, cancelled, diverted

    public var isFinal: Bool { self == .landed || self == .cancelled }
    public var isAirborne: Bool { self == .enRoute || self == .diverted }
}

/// Estado normalizado de un vuelo, independiente del proveedor.
public struct FlightStatusSnapshot: Codable, Hashable, Sendable {
    public struct Movement: Codable, Hashable, Sendable {
        public var airport: String
        public var scheduled: Date?
        /// Mejor hora conocida: la real de pista si existe, si no la prevista por la aerolínea o el aeropuerto.
        public var estimated: Date?
        public var terminal: String?
        public var gate: String?
        public var checkInDesk: String?
        public var baggageBelt: String?

        public init(airport: String, scheduled: Date? = nil, estimated: Date? = nil, terminal: String? = nil,
                    gate: String? = nil, checkInDesk: String? = nil, baggageBelt: String? = nil) {
            self.airport = airport; self.scheduled = scheduled; self.estimated = estimated; self.terminal = terminal
            self.gate = gate; self.checkInDesk = checkInDesk; self.baggageBelt = baggageBelt
        }
        public var best: Date? { estimated ?? scheduled }
        public var delayMinutes: Int {
            guard let scheduled, let estimated else { return 0 }
            return Int((estimated.timeIntervalSince(scheduled) / 60).rounded())
        }
    }

    public var number: String
    public var phase: FlightPhase
    public var departure: Movement
    public var arrival: Movement
    public var aircraftModel: String?
    public var registration: String?
    /// Dirección ICAO de 24 bits: identifica al avión en ADS-B.
    public var icao24: String?
    public var callSign: String?
    public var position: AircraftPosition?
    public var updated: Date

    public init(number: String, phase: FlightPhase, departure: Movement, arrival: Movement, aircraftModel: String? = nil,
                registration: String? = nil, icao24: String? = nil, callSign: String? = nil, position: AircraftPosition? = nil, updated: Date) {
        self.number = number; self.phase = phase; self.departure = departure; self.arrival = arrival
        self.aircraftModel = aircraftModel; self.registration = registration; self.icao24 = icao24
        self.callSign = callSign; self.position = position; self.updated = updated
    }

    /// Fracción recorrida según los horarios, para cuando no hay posición real.
    public func progress(at now: Date) -> Double {
        if phase == .landed { return 1 }
        guard phase.isAirborne, let a = departure.best, let b = arrival.best, b > a else { return 0 }
        return min(0.99, max(0, now.timeIntervalSince(a) / b.timeIntervalSince(a)))
    }
}

public struct AircraftPosition: Codable, Hashable, Sendable {
    public var coordinate: Coordinate
    public var track: Double?
    public var groundSpeedKmh: Double?
    public var altitudeMeters: Double?
    public var onGround: Bool
    public var reportedAt: Date

    public init(coordinate: Coordinate, track: Double? = nil, groundSpeedKmh: Double? = nil, altitudeMeters: Double? = nil,
                onGround: Bool = false, reportedAt: Date) {
        self.coordinate = coordinate; self.track = track; self.groundSpeedKmh = groundSpeedKmh
        self.altitudeMeters = altitudeMeters; self.onGround = onGround; self.reportedAt = reportedAt
    }

    /// Posición extrapolada unos segundos. Pasados dos minutos sin señal se queda en la última conocida.
    public func projected(to now: Date) -> Coordinate {
        let dt = now.timeIntervalSince(reportedAt)
        guard !onGround, let track, let groundSpeedKmh, dt > 0, dt <= 120 else { return coordinate }
        return Geo.project(coordinate, bearing: track, km: groundSpeedKmh * dt / 3600)
    }
}
