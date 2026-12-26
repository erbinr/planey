import Foundation
import PlaneyCore
import SwiftData

// Compatible con CloudKit: todo tiene valor por defecto, las relaciones son opcionales y no hay atributos únicos.
// La unicidad la garantiza `FlightStore`.

/// Dueño de todos los datos guardados. Cada persona que use la app tiene el suyo.
@Model
final class UserProfile {
    var id = UUID()
    var name = ""
    var homeAirport: String?
    var createdAt = Date.now
    var gmailAddress: String?
    var gmailLastSync: Date?
    var transport = Transport.car.rawValue
    var checkedBag = false
    /// Minutos de antelación en el aeropuerto: vuelos sin control de pasaportes y con él.
    var leadShort = 90
    var leadLong = 150
    var connectionMargin = 0

    @Relationship(deleteRule: .cascade, inverse: \Flight.profile) var flights: [Flight]?
    @Relationship(deleteRule: .cascade, inverse: \FlightConnection.profile) var connections: [FlightConnection]?
    @Relationship(deleteRule: .cascade, inverse: \ProcessedMail.profile) var mails: [ProcessedMail]?

    init(name: String, homeAirport: String? = nil) {
        self.name = name
        self.homeAirport = homeAirport
    }

    var allFlights: [Flight] { (flights ?? []).filter { !$0.dismissed } }
    var links: [FlightConnection] { connections ?? [] }
}

enum Transport: String, CaseIterable, Identifiable {
    case car, transit, walk
    var id: String { rawValue }
    var label: String { switch self { case .car: "Coche o taxi"; case .transit: "Transporte público"; case .walk: "A pie" } }
    var symbol: String { switch self { case .car: "car.fill"; case .transit: "tram.fill"; case .walk: "figure.walk" } }
}

@Model
final class Flight {
    var id = UUID()
    var carrier = ""
    var number = 0
    var suffix = ""
    var from = ""
    var to = ""
    var dayISO = ""
    var departure: Date?
    var arrival: Date?
    var confirmation: String?
    var passenger: String?
    var seat: String?
    var cabin: String?
    var source = ""
    var needsReview = false
    /// Descartado por el usuario: se conserva oculto para que el siguiente correo no lo vuelva a proponer.
    var dismissed = false
    var cancelled = false
    var snapshotData: Data?
    var snapshotAt: Date?
    var inboundData: Data?
    var inboundAt: Date?
    var profile: UserProfile?
    @Relationship(deleteRule: .cascade, inverse: \BoardingPass.flight) var passes: [BoardingPass]?

    init(draft: FlightDraft, profile: UserProfile, needsReview: Bool) {
        carrier = draft.number.carrier; number = draft.number.number; suffix = draft.number.suffix
        from = draft.from; to = draft.to; dayISO = draft.day.description
        departure = draft.departure; arrival = draft.arrival; confirmation = draft.confirmation
        passenger = draft.passenger; seat = draft.seat; cabin = draft.cabin
        cancelled = draft.cancelled; source = draft.source.rawValue
        self.needsReview = needsReview
        self.profile = profile
    }

    var flightNumber: FlightNumber { FlightNumber(carrier: carrier, number: "\(number)\(suffix)") ?? FlightNumber("XX1")! }
    var day: LocalDate { LocalDate(iso: dayISO) ?? LocalDate(.now, in: .current) }
    var origin: Airport? { AirportDatabase.shared[from] }
    var destination: Airport? { AirportDatabase.shared[to] }
    var fromZone: TimeZone { origin?.timeZone ?? .current }
    var toZone: TimeZone { destination?.timeZone ?? .current }
    var airlineName: String { Airlines.name(carrier) ?? carrier }

    var draft: FlightDraft {
        FlightDraft(number: flightNumber, from: from, to: to, day: day, departure: departure, arrival: arrival, confirmation: confirmation,
                    passenger: passenger, seat: seat, cabin: cabin, cancelled: cancelled, source: .init(rawValue: source) ?? .manual)
    }

    func absorb(_ d: FlightDraft, needsReview review: Bool) {
        let m = draft.merged(with: d)
        departure = m.departure; arrival = m.arrival; confirmation = m.confirmation; passenger = m.passenger
        seat = m.seat; cabin = m.cabin; cancelled = m.cancelled; source = m.source.rawValue
        if !review { needsReview = false }
    }

    var snapshot: FlightStatusSnapshot? {
        get { snapshotData.flatMap { try? JSONDecoder().decode(FlightStatusSnapshot.self, from: $0) } }
        set { snapshotData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
    var inboundRotation: [FlightStatusSnapshot] {
        get { inboundData.flatMap { try? JSONDecoder().decode([FlightStatusSnapshot].self, from: $0) } ?? [] }
        set { inboundData = try? JSONEncoder().encode(newValue) }
    }

    /// Lo último conocido: el estado en vivo o, si aún no hay, lo que decía la reserva.
    var status: FlightStatusSnapshot {
        snapshot ?? FlightStatusSnapshot(number: flightNumber.description, phase: cancelled ? .cancelled : .scheduled,
                                         departure: .init(airport: from, scheduled: departure), arrival: .init(airport: to, scheduled: arrival), updated: .now)
    }
    var scheduledDeparture: Date? { snapshot?.departure.scheduled ?? departure }
    var timeKnown: Bool { scheduledDeparture != nil }
    /// Para ordenar y calcular ventanas; sin hora conocida se usa el mediodía local.
    var bestDeparture: Date { status.departure.best ?? day.date(hour: 12, in: fromZone) }
    var bestArrival: Date {
        status.arrival.best ?? bestDeparture.addingTimeInterval(FlightMath.estimatedDuration(km: AirportDatabase.shared.distanceKm(from, to) ?? 1000))
    }
    var isCancelled: Bool { cancelled || snapshot?.phase == .cancelled }
    var isPast: Bool {
        if snapshot?.phase == .landed { return bestArrival.addingTimeInterval(2 * 3600) < .now }
        // Sin confirmación de aterrizaje se da margen: puede venir muy retrasado.
        return bestArrival.addingTimeInterval((timeKnown ? 6 : 14) * 3600) < .now
    }
    var inbound: InboundAssessment? {
        snapshot.flatMap { InboundAircraft.assess(rotation: inboundRotation, mine: $0) }
    }
    var flown: FlownFlight {
        FlownFlight(number: flightNumber, from: from, to: to, day: day, departure: status.departure.best, arrival: status.arrival.best)
    }
}

@Model
final class BoardingPass {
    var id = UUID()
    var payload = ""
    var format = BarcodeFormat.aztec.rawValue
    var passenger = ""
    var seat: String?
    var sequence: String?
    var addedAt = Date.now
    /// PDF, imagen o .pkpass original, guardado en el dispositivo.
    @Attribute(.externalStorage) var original: Data?
    var originalName: String?
    var flight: Flight?

    init(payload: String, format: BarcodeFormat, passenger: String, seat: String?, sequence: String?, original: Data?, originalName: String?) {
        self.payload = payload; self.format = format.rawValue; self.passenger = passenger; self.seat = seat
        self.sequence = sequence; self.original = original; self.originalName = originalName
    }
}

@Model
final class FlightConnection {
    var id = UUID()
    var firstID = UUID()
    var secondID = UUID()
    var mode = LayoverMode.protected.rawValue
    var profile: UserProfile?

    init(first: Flight, second: Flight, mode: LayoverMode, profile: UserProfile) {
        firstID = first.id; secondID = second.id; self.mode = mode.rawValue; self.profile = profile
    }
    var layoverMode: LayoverMode { LayoverMode(rawValue: mode) ?? .protected }
}

@Model
final class ProcessedMail {
    var messageID = ""
    var profile: UserProfile?
    init(messageID: String, profile: UserProfile) { self.messageID = messageID; self.profile = profile }
}

extension LayoverMode {
    var label: String {
        switch self {
        case .protected: "Conexión en la misma reserva"
        case .selfTransfer: "Billetes separados"
        case .leaveAirport: "Voy a salir del aeropuerto"
        }
    }
    var explanation: String {
        switch self {
        case .protected: "La maleta va facturada hasta el final y no sales de la zona de embarque."
        case .selfTransfer: "Recoges la maleta, facturas y pasas el control de nuevo. Si pierdes el segundo vuelo, nadie te recoloca."
        case .leaveAirport: "Calculo cuánto tiempo tienes fuera y a qué hora debes volver."
        }
    }
}
