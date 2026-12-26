import Foundation

public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double, longitude: Double
    public init(latitude: Double, longitude: Double) { self.latitude = latitude; self.longitude = longitude }
}

public enum Geo {
    static let earthRadiusKm = 6371.0088

    public static func distanceKm(_ a: Coordinate, _ b: Coordinate) -> Double {
        2 * earthRadiusKm * asin(min(1, sqrt(haversine(a, b))))
    }

    private static func haversine(_ a: Coordinate, _ b: Coordinate) -> Double {
        let p1 = a.latitude.rad, p2 = b.latitude.rad
        let dp = p2 - p1, dl = (b.longitude - a.longitude).rad
        return pow(sin(dp / 2), 2) + cos(p1) * cos(p2) * pow(sin(dl / 2), 2)
    }

    /// Punto a una fracción (0…1) de la ruta ortodrómica.
    public static func interpolate(_ a: Coordinate, _ b: Coordinate, fraction: Double) -> Coordinate {
        let d = distanceKm(a, b) / earthRadiusKm
        guard d > 1e-9 else { return a }
        let f = min(1, max(0, fraction))
        let A = sin((1 - f) * d) / sin(d), B = sin(f * d) / sin(d)
        let (p1, l1, p2, l2) = (a.latitude.rad, a.longitude.rad, b.latitude.rad, b.longitude.rad)
        let x = A * cos(p1) * cos(l1) + B * cos(p2) * cos(l2)
        let y = A * cos(p1) * sin(l1) + B * cos(p2) * sin(l2)
        let z = A * sin(p1) + B * sin(p2)
        return Coordinate(latitude: atan2(z, sqrt(x * x + y * y)).deg, longitude: atan2(y, x).deg)
    }

    public static func bearing(from a: Coordinate, to b: Coordinate) -> Double {
        let (p1, p2, dl) = (a.latitude.rad, b.latitude.rad, (b.longitude - a.longitude).rad)
        let deg = atan2(sin(dl) * cos(p2), cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)).deg
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Avanza desde un punto con rumbo y distancia: suaviza el avión entre dos lecturas ADS-B.
    public static func project(_ a: Coordinate, bearing: Double, km: Double) -> Coordinate {
        let d = km / earthRadiusKm, t = bearing.rad, p1 = a.latitude.rad
        let p2 = asin(sin(p1) * cos(d) + cos(p1) * sin(d) * cos(t))
        let l2 = a.longitude.rad + atan2(sin(t) * sin(d) * cos(p1), cos(d) - sin(p1) * sin(p2))
        return Coordinate(latitude: p2.deg, longitude: (l2.deg + 540).truncatingRemainder(dividingBy: 360) - 180)
    }
}

private extension Double {
    var rad: Double { self * .pi / 180 }
    var deg: Double { self * 180 / .pi }
}
