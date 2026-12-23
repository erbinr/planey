import Foundation
import PlaneyCore

enum FlightData {
    /// `maxAge`: antigüedad que se acepta de la caché del Worker, para no gastar cuota de más.
    static func status(_ number: FlightNumber, on day: LocalDate, from: String, to: String, maxAge: TimeInterval) async throws -> FlightStatusSnapshot? {
        AeroDataBox.pick(try await flights("number/\(number)/\(day)", maxAge: maxAge), from: from, to: to)
    }

    static func rotation(registration: String, on day: LocalDate, maxAge: TimeInterval) async throws -> [FlightStatusSnapshot] {
        let reg = registration.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-"))) ?? registration
        return try await flights("reg/\(reg)/\(day)", maxAge: maxAge)
    }

    private static func flights(_ path: String, maxAge: TimeInterval) async throws -> [FlightStatusSnapshot] {
        let base: String
        var headers: [String: String] = [:]
        switch AppSettings.provider {
        case .worker:
            guard let url = AppSettings.workerURL, let secret = AppSettings.workerSecret else { throw ServiceError("Falta configurar el Worker en Perfil.") }
            base = url.absoluteString.trimmingCharacters(in: .init(charactersIn: "/")) + "/v1"
            headers["Authorization"] = "Bearer \(secret)"
            headers["X-Max-Age"] = "\(Int(maxAge))"
        case .rapidAPI:
            guard let key = AppSettings.flightKey else { throw ServiceError("Falta la clave de AeroDataBox en Perfil.") }
            base = "https://aerodatabox.p.rapidapi.com"
            headers = ["X-RapidAPI-Key": key, "X-RapidAPI-Host": "aerodatabox.p.rapidapi.com"]
        case .apiMarket:
            guard let key = AppSettings.flightKey else { throw ServiceError("Falta la clave de AeroDataBox en Perfil.") }
            base = "https://prod.api.market/api/v1/aedbx/aerodatabox"
            headers = ["x-api-market-key": key]
        }
        guard let url = URL(string: "\(base)/flights/\(path)?withAircraftImage=false&withLocation=true") else { throw ServiceError("Dirección no válida.") }
        var r = URLRequest(url: url)
        headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        return try AeroDataBox.decode(try await HTTP.data(r, service: "AeroDataBox"))
    }
}

/// Posición ADS-B de redes comunitarias gratuitas; no consume la cuota de AeroDataBox.
actor LivePositions {
    static let shared = LivePositions()
    private var lastRequest = Date.distantPast

    func position(icao24: String) async -> AircraftPosition? {
        guard icao24.count == 6, icao24.allSatisfy(\.isHexDigit) else { return nil }
        for base in ["https://api.airplanes.live/v2/hex/", "https://api.adsb.lol/v2/hex/"] {
            // El límite de airplanes.live es de una petición por segundo.
            let wait = 1.1 - Date.now.timeIntervalSince(lastRequest)
            lastRequest = .now.addingTimeInterval(max(0, wait))
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let url = URL(string: base + icao24) else { return nil }
            if let data = try? await HTTP.data(URLRequest(url: url), service: "ADS-B"), let p = try? ADSB.decode(data) { return p }
        }
        return nil
    }
}

struct WeatherReport {
    let point: WeatherPoint?
    let events: [WeatherEvent]
    /// Parte oficial del aeropuerto; solo cuando faltan menos de 24 h.
    let taf: String?
    let hazards: [String]
}

actor WeatherService {
    static let shared = WeatherService()
    private var cache: [String: (at: Date, report: WeatherReport)] = [:]

    func report(for airport: Airport, at date: Date) async throws -> WeatherReport? {
        let ahead = date.timeIntervalSinceNow
        guard ahead < 15 * 86_400, ahead > -86_400 else { return nil }
        let key = "\(airport.iata)|\(Int(date.timeIntervalSince1970 / 3600))"
        if let c = cache[key], c.at.timeIntervalSinceNow > -1800 { return c.report }
        let points = try OpenMeteo.decode(try await HTTP.data(URLRequest(url: OpenMeteo.url(airport.coordinate, around: date)), service: "Open-Meteo"))
        var taf: String?
        if abs(ahead) < 86_400, airport.icao.count == 4 {
            taf = (try? await HTTP.data(URLRequest(url: AerodromeReport.url(icao: airport.icao, kind: "taf")), service: "Aviation Weather"))
                .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
        }
        let report = WeatherReport(point: WeatherAnalysis.nearest(points, to: date),
                                   events: WeatherAnalysis.events(points, around: date, zone: airport.timeZone),
                                   taf: taf, hazards: taf.map(AerodromeReport.hazards) ?? [])
        cache[key] = (.now, report)
        return report
    }
}
