import Foundation

public struct WeatherPoint: Codable, Hashable, Sendable {
    public var time: Date
    public var temperature: Double
    public var precipitationProbability: Double?
    public var precipitation: Double?
    public var code: Int
    public var wind: Double
    public var gusts: Double?
    public var visibility: Double?
}

public struct WeatherEvent: Codable, Hashable, Sendable, Identifiable {
    public enum Severity: Int, Codable, Sendable, Comparable {
        case notice, warning
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public let title: String, detail: String, symbol: String
    public let severity: Severity
    public var id: String { title }
}

public enum OpenMeteo {
    public static func url(_ c: Coordinate, around date: Date) -> URL {
        let start = LocalDate(date.addingTimeInterval(-6 * 3600), in: .gmt), end = LocalDate(date.addingTimeInterval(6 * 3600), in: .gmt)
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", c.latitude)), .init(name: "longitude", value: String(format: "%.3f", c.longitude)),
            .init(name: "hourly", value: "temperature_2m,precipitation_probability,precipitation,weather_code,wind_speed_10m,wind_gusts_10m,visibility"),
            .init(name: "timeformat", value: "unixtime"), .init(name: "timezone", value: "GMT"),
            .init(name: "start_date", value: "\(start)"), .init(name: "end_date", value: "\(end)"),
        ]
        return u.url!
    }

    struct Response: Decodable {
        struct Hourly: Decodable {
            let time: [Double]
            let temperature_2m: [Double?], weather_code: [Double?], wind_speed_10m: [Double?]
            let precipitation_probability: [Double?]?, precipitation: [Double?]?, wind_gusts_10m: [Double?]?, visibility: [Double?]?
        }
        let hourly: Hourly
    }

    public static func decode(_ data: Data) throws -> [WeatherPoint] {
        let h = try JSONDecoder().decode(Response.self, from: data).hourly
        func at(_ a: [Double?]?, _ i: Int) -> Double? { a.flatMap { i < $0.count ? $0[i] : nil } }
        return h.time.indices.compactMap { i in
            guard let t = at(h.temperature_2m, i), let code = at(h.weather_code, i), let w = at(h.wind_speed_10m, i) else { return nil }
            return WeatherPoint(time: Date(timeIntervalSince1970: h.time[i]), temperature: t, precipitationProbability: at(h.precipitation_probability, i),
                                precipitation: at(h.precipitation, i), code: Int(code), wind: w, gusts: at(h.wind_gusts_10m, i), visibility: at(h.visibility, i))
        }
    }
}

public enum WeatherAnalysis {
    public static func nearest(_ points: [WeatherPoint], to date: Date) -> WeatherPoint? {
        points.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
            .flatMap { abs($0.time.timeIntervalSince(date)) <= 5400 ? $0 : nil }
    }

    /// Fenómenos relevantes para volar en las ±2 h de la salida o la llegada.
    public static func events(_ points: [WeatherPoint], around date: Date, zone: TimeZone) -> [WeatherEvent] {
        let window = points.filter { abs($0.time.timeIntervalSince(date)) <= 2 * 3600 + 1800 }.sorted { $0.time < $1.time }
        func hours(_ hit: [WeatherPoint]) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "es_ES"); f.timeZone = zone; f.dateFormat = "HH:mm"
            let a = f.string(from: hit.first!.time), b = f.string(from: hit.last!.time)
            return a == b ? "hacia las \(a)" : "entre las \(a) y las \(b)"
        }
        var out: [WeatherEvent] = []
        func check(_ title: String, _ symbol: String, _ severity: WeatherEvent.Severity, _ test: (WeatherPoint) -> Bool, _ detail: ([WeatherPoint]) -> String) {
            let hit = window.filter(test)
            if !hit.isEmpty { out.append(.init(title: title, detail: detail(hit), symbol: symbol, severity: severity)) }
        }
        check("Tormenta", "cloud.bolt.rain.fill", .warning, { $0.code >= 95 }) {
            "Tormentas previstas \(hours($0))\($0.contains { $0.code >= 96 } ? ", con posible granizo" : ""). Pueden parar la carga de equipajes y retrasar despegues."
        }
        check("Lluvia o llovizna helada", "cloud.sleet.fill", .warning, { [56, 57, 66, 67].contains($0.code) }) {
            "Prevista \(hours($0)). Suele obligar a deshelar los aviones antes de salir."
        }
        check("Nieve", "cloud.snow.fill", .warning, { (71...77).contains($0.code) || [85, 86].contains($0.code) }) {
            "Nevadas \(hours($0)). Posibles esperas por deshielo y limpieza de pista."
        }
        check("Viento fuerte", "wind", .warning, { ($0.gusts ?? 0) >= 65 }) {
            "Rachas de hasta \(Int($0.compactMap(\.gusts).max()!)) km/h \(hours($0)). Puede haber retrasos o turbulencia al despegar y aterrizar."
        }
        check("Niebla", "cloud.fog.fill", .warning, { [45, 48].contains($0.code) || ($0.visibility ?? .infinity) < 1000 }) {
            let km = $0.compactMap(\.visibility).min().map { String(format: " (visibilidad mínima %.1f km)", locale: Locale(identifier: "es_ES"), $0 / 1000) } ?? ""
            return "Niebla \(hours($0))\(km). El aeropuerto puede reducir el ritmo de operaciones."
        }
        check("Lluvia intensa", "cloud.heavyrain.fill", .notice, { [65, 82].contains($0.code) || ($0.precipitation ?? 0) >= 7 }) {
            "Lluvia fuerte \(hours($0)). Cuenta con más tráfico de camino al aeropuerto."
        }
        check("Calor extremo", "thermometer.sun.fill", .notice, { $0.temperature >= 39 }) {
            "Hasta \(Int($0.map(\.temperature).max()!.rounded())) °C \(hours($0))."
        }
        return out.sorted { $0.severity > $1.severity }
    }

    public static func describe(code: Int) -> (text: String, symbol: String) {
        switch code {
        case 0: ("Despejado", "sun.max.fill")
        case 1, 2: ("Poco nuboso", "cloud.sun.fill")
        case 3: ("Nublado", "cloud.fill")
        case 45, 48: ("Niebla", "cloud.fog.fill")
        case 51...57: ("Llovizna", "cloud.drizzle.fill")
        case 61...67: ("Lluvia", "cloud.rain.fill")
        case 71...77: ("Nieve", "cloud.snow.fill")
        case 80...82: ("Chubascos", "cloud.heavyrain.fill")
        case 85, 86: ("Chubascos de nieve", "cloud.snow.fill")
        case 95...99: ("Tormenta", "cloud.bolt.rain.fill")
        default: ("Sin datos", "questionmark")
        }
    }
}

/// Partes oficiales de aeródromo (aviationweather.gov).
public enum AerodromeReport {
    public static func url(icao: String, kind: String) -> URL {
        URL(string: "https://aviationweather.gov/api/data/\(kind)?ids=\(icao)&format=raw")!
    }

    /// Fenómenos significativos de un METAR/TAF en palabras. El TAF se devuelve entero: cubre todo su periodo de validez.
    public static func hazards(_ raw: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) { if !out.contains(s) { out.append(s) } }
        for t in raw.uppercased().split(whereSeparator: \.isWhitespace).map(String.init) where t != "NSW" {
            if weather.first(in: t) != nil {
                if t.contains("TS") { add("tormenta") }
                if t.contains("FZ") && !t.contains("FG") { add("precipitación helada") }
                if t.contains("GR") || t.contains("GS") { add("granizo") }
                if t.contains("SN") { add(t.hasPrefix("+") ? "nieve fuerte" : "nieve") }
                if t.contains("FG") { add("niebla") }
                if t.hasPrefix("+"), t.contains("RA") { add("lluvia fuerte") }
                if t.contains("SQ") { add("turbonada") }
                if t.contains("VA") { add("ceniza volcánica") }
            }
            if t.hasSuffix("CB"), clouds.first(in: t) != nil { add("cumulonimbos") }
            if let g = gust.first(in: t)?[1].flatMap({ Int($0) }) {
                let kmh = t.hasSuffix("MPS") ? Double(g) * 3.6 : Double(g) * 1.852
                if kmh >= 65 { add("rachas de \(Int(kmh.rounded())) km/h") }
            }
        }
        return out
    }
    private static let weather = Rx(#"^(\+|-|VC)?(MI|BC|PR|DR|BL|SH|TS|FZ)?(DZ|RA|SN|SG|PL|GR|GS|UP|FG|BR|SQ|VA|FC|HZ|DU|SA|FU)*$"#)
    private static let clouds = Rx(#"^(FEW|SCT|BKN|OVC)\d{3}CB$"#)
    private static let gust = Rx(#"^(?:\d{3}|VRB)\d{2,3}G(\d{2,3})(?:KT|MPS)$"#)
}
