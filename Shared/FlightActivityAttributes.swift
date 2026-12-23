import ActivityKit
import Foundation

/// El Worker construye este mismo JSON para los push: si cambias un campo aquí, cámbialo también en worker/src/activity.ts.
struct FlightActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: String
        /// Segundos Unix: evita depender de cómo codifica fechas JSONDecoder en ActivityKit.
        var departure: Double
        var arrival: Double
        var departureDelay: Int
        var arrivalDelay: Int
        var gate: String?
        var terminal: String?
        var arrivalTerminal: String?
        var belt: String?

        var departureDate: Date { Date(timeIntervalSince1970: departure) }
        var arrivalDate: Date { Date(timeIntervalSince1970: max(arrival, departure + 60)) }
        var isAirborne: Bool { phase == "enRoute" || phase == "diverted" }
    }

    var flightID: String
    var number: String
    var from: String
    var to: String
    var toCity: String
    var fromZone: String
    var toZone: String
}
