import SwiftUI
import UIKit

/// Identidad de Planey: papel cálido, tinta petróleo y albaricoque, con cifras en serif como en un cuaderno de viaje.
enum Theme {
    static let paper = dynamic(0xF6F1E7, 0x10191B)
    static let card = dynamic(0xFFFDF8, 0x1A2629)
    static let ink = dynamic(0x12363C, 0xEAF1EE)
    static let petrol = dynamic(0x0E5C63, 0x5FB7BC)
    static let apricot = dynamic(0xC4561B, 0xFF9D5C)
    static let good = dynamic(0x2F7046, 0x7CCB93)
    static let bad = dynamic(0xB3261E, 0xFF8A80)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }
    private static func rgb(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

extension Font {
    static func figure(_ style: Font.TextStyle, _ weight: Font.Weight = .semibold) -> Font { .system(style, design: .serif, weight: weight) }
}

extension Int {
    /// Miles con punto, como el resto de la interfaz, sea cual sea la región del teléfono.
    var grouped: String { formatted(.number.grouping(.automatic).locale(Locale(identifier: "es_ES"))) }
}

extension Date {
    func clock(_ zone: TimeZone) -> String {
        var s = Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale(identifier: "es_ES"))
        s.timeZone = zone
        return formatted(s)
    }
    func dayLabel(_ zone: TimeZone, year: Bool = false) -> String {
        var s = Date.FormatStyle(locale: Locale(identifier: "es_ES")).weekday(.abbreviated).day().month(.abbreviated)
        if year { s = s.year() }
        s.timeZone = zone
        return formatted(s)
    }
}

/// Resumen que la app deja en el App Group para el widget de inicio.
struct NextFlightSummary: Codable {
    var number: String, from: String, to: String, toCity: String
    var departure: Date, arrival: Date
    var fromZone: String, toZone: String
    var gate: String?, terminal: String?
    var delay: Int

    static let key = "nextFlight"
    static var defaults: UserDefaults? {
        (Bundle.main.object(forInfoDictionaryKey: "PlaneyAppGroup") as? String).flatMap(UserDefaults.init(suiteName:))
    }
    static func load() -> NextFlightSummary? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    static func save(_ value: NextFlightSummary?) {
        defaults?.set(value.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }
}
