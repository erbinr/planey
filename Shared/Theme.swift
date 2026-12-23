import PlaneyCore
import SwiftUI
import UIKit

/// Identidad de Planey. El color fuerte lo pone el cielo real de cada vuelo (`SkyStrip`); el resto se mantiene callado.
/// El amarillo de señalización se reserva para lo que hay que buscar ahora en el aeropuerto.
enum Theme {
    static let mist = dynamic(0xEEF2F6, 0x0D1326)
    static let raised = dynamic(0xFFFFFF, 0x182040)
    static let ink = dynamic(0x141B34, 0xEDF1FA)
    static let action = dynamic(0x1F4FA3, 0x8DB4FF)
    static let line = dynamic(0xCBD4E0, 0x2C3658)
    static let sign = Color(UIColor(hex: 0xFFC800))
    static let signInk = Color(UIColor(hex: 0x141414))
    static let good = dynamic(0x1D6B45, 0x74D3A0)
    static let late = dynamic(0x9A4B00, 0xFFB454)
    static let bad = dynamic(0xB3202C, 0xFF8C90)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

private extension UIColor {
    convenience init(hex v: UInt32) {
        self.init(red: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

extension Font {
    /// B612, la letra de las cabinas de Airbus: códigos, horas y cifras.
    static func cockpit(_ size: CGFloat, bold: Bool = true, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(bold ? "B612-Bold" : "B612-Regular", size: size, relativeTo: style)
    }
}

/// Color del cielo según la altura del sol.
enum SkyColor {
    private static let stops: [(Double, (Double, Double, Double))] = [
        (-18, (12, 18, 52)), (-10, (30, 42, 98)), (-5, (82, 84, 148)), (-1, (214, 132, 128)), (2, (250, 188, 120)),
        (7, (246, 222, 172)), (14, (164, 208, 238)), (35, (92, 164, 230)), (60, (54, 128, 212)),
    ]
    static func at(_ altitude: Double) -> Color {
        guard let hi = stops.firstIndex(where: { $0.0 >= altitude }) else { return rgb(stops.last!.1) }
        guard hi > 0 else { return rgb(stops[0].1) }
        let (a, b) = (stops[hi - 1], stops[hi]), t = (altitude - a.0) / (b.0 - a.0)
        return rgb((a.1.0 + (b.1.0 - a.1.0) * t, a.1.1 + (b.1.1 - a.1.1) * t, a.1.2 + (b.1.2 - a.1.2) * t))
    }
    private static func rgb(_ c: (Double, Double, Double)) -> Color { Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255) }
}

/// Firma de la app: la luz que se cruza entre el origen y el destino, con el avión en su sitio.
struct SkyStrip: View {
    let altitudes: [Double]
    /// `nil` = sin avión (vuelos pasados o miniaturas).
    var progress: Double?

    init(from: String, to: String, departure: Date?, arrival: Date?, progress: Double? = nil) {
        if let a = AirportDatabase.shared[from], let b = AirportDatabase.shared[to], let departure, let arrival, arrival > departure {
            altitudes = Sky.along(from: a.coordinate, to: b.coordinate, departure: departure, arrival: arrival)
        } else { altitudes = [] }
        self.progress = progress
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                if altitudes.isEmpty { Theme.line } else {
                    LinearGradient(colors: altitudes.map(SkyColor.at), startPoint: .leading, endPoint: .trailing)
                }
                if let progress {
                    let x = 22 + (g.size.width - 44) * min(1, max(0, progress))
                    Rectangle().fill(.white).frame(width: x, height: 2)
                    Image(systemName: "airplane").font(.system(size: min(26, g.size.height * 0.5), weight: .bold)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 2).position(x: x, y: g.size.height / 2)
                }
            }
        }
        .accessibilityElement().accessibilityLabel(altitudes.isEmpty ? "Horario sin confirmar" : Sky.describe(altitudes))
    }
}

/// Señal de aeropuerto: puerta o cinta, lo que toca buscar en este momento.
struct Sign: View {
    let label: String, value: String
    var size: CGFloat = 22
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.system(size: size * 0.6, weight: .medium))
            Text(value).font(.cockpit(size)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(Theme.signInk).padding(.horizontal, size * 0.45).padding(.vertical, size * 0.2)
        .background(Theme.sign, in: .rect(cornerRadius: 4))
        .accessibilityElement(children: .combine)
    }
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
