import Foundation

/// La luz que se cruza en un vuelo, calculada con la posición del sol.
public enum Sky {
    /// Altura del sol en grados sobre el horizonte (aproximación con error inferior a 1°).
    public static func sunAltitude(at c: Coordinate, _ date: Date) -> Double {
        let d = date.timeIntervalSince1970 / 86_400 - 10_957.5 // días desde J2000
        let g = rad(357.529 + 0.98560028 * d), q = 280.459 + 0.98564736 * d
        let lon = rad(q + 1.915 * sin(g) + 0.020 * sin(2 * g)), tilt = rad(23.439 - 0.00000036 * d)
        let declination = asin(sin(tilt) * sin(lon))
        let ascension = atan2(cos(tilt) * sin(lon), cos(lon))
        let sidereal = rad(280.46061837 + 360.98564736629 * d + c.longitude)
        let lat = rad(c.latitude)
        return asin(sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(sidereal - ascension)) * 180 / .pi
    }

    /// Altura del sol en puntos equidistantes de la ruta.
    public static func along(from a: Coordinate, to b: Coordinate, departure: Date, arrival: Date, samples: Int = 24) -> [Double] {
        (0..<max(2, samples)).map { i in
            let f = Double(i) / Double(max(2, samples) - 1)
            return sunAltitude(at: Geo.interpolate(a, b, fraction: f), departure.addingTimeInterval(arrival.timeIntervalSince(departure) * f))
        }
    }

    /// "Sales de día y llegas de noche".
    public static func describe(_ altitudes: [Double]) -> String {
        guard let a = altitudes.first, let b = altitudes.last else { return "" }
        let start = word(a), end = word(b)
        if start != end { return "Sales \(start) y llegas \(end)" }
        let other = altitudes.contains { word($0) != start && abs($0) > 6 }
        return other ? "Sales y llegas \(start), con \(start == "de noche" ? "luz" : "noche") por el camino" : "Todo el vuelo \(start)"
    }

    private static func word(_ altitude: Double) -> String { altitude > 0 ? "de día" : altitude > -6 ? "en el crepúsculo" : "de noche" }
    private static func rad(_ d: Double) -> Double { d * .pi / 180 }
}
