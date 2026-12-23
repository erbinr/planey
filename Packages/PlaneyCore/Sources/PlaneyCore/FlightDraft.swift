import Foundation

/// Vuelo detectado en cualquier fuente, antes de guardarse.
public struct FlightDraft: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable { case manual, boardingPass, emailStructured, emailText }

    public var number: FlightNumber
    public var from: String
    public var to: String
    public var day: LocalDate
    public var departure: Date?
    public var arrival: Date?
    public var confirmation: String?
    public var passenger: String?
    public var seat: String?
    public var cabin: String?
    public var cancelled = false
    public var source: Source

    public init(number: FlightNumber, from: String, to: String, day: LocalDate, departure: Date? = nil, arrival: Date? = nil,
                confirmation: String? = nil, passenger: String? = nil, seat: String? = nil, cabin: String? = nil,
                cancelled: Bool = false, source: Source) {
        self.number = number; self.from = from; self.to = to; self.day = day
        self.departure = departure; self.arrival = arrival; self.confirmation = confirmation
        self.passenger = passenger; self.seat = seat; self.cabin = cabin
        self.cancelled = cancelled; self.source = source
    }

    /// El mismo vuelo llega en la reserva, el recordatorio, el check-in y la tarjeta: todos comparten clave.
    public var key: String { "\(number)|\(day)|\(from)" }

    /// El texto libre es una interpretación, así que esos vuelos pasan por revisión del usuario.
    public var needsReview: Bool { source == .emailText }

    /// Funde otra lectura del mismo vuelo. Mandan los datos de la fuente más fiable; los huecos se rellenan.
    public func merged(with other: FlightDraft) -> FlightDraft {
        let (a, b) = other.source.trust > source.trust ? (other, self) : (self, other)
        var r = a
        r.departure = a.departure ?? b.departure
        r.arrival = a.arrival ?? b.arrival
        r.confirmation = a.confirmation ?? b.confirmation
        r.passenger = a.passenger ?? b.passenger
        r.seat = a.seat ?? b.seat
        r.cabin = a.cabin ?? b.cabin
        r.cancelled = a.cancelled || b.cancelled
        return r
    }

    public static func deduplicated(_ drafts: [FlightDraft]) -> [FlightDraft] {
        var order: [String] = [], map: [String: FlightDraft] = [:]
        for d in drafts {
            if let old = map[d.key] { map[d.key] = old.merged(with: d) } else { map[d.key] = d; order.append(d.key) }
        }
        return order.map { map[$0]! }
    }
}

extension FlightDraft.Source {
    var trust: Int {
        switch self {
        case .manual: 3
        case .boardingPass: 2
        case .emailStructured: 1
        case .emailText: 0
        }
    }
}
