import Foundation

public struct Airport: Hashable, Sendable, Identifiable {
    public let iata: String, icao: String, name: String, city: String, countryCode: String
    public let coordinate: Coordinate
    public let timeZone: TimeZone
    public var id: String { iata }
    public var displayCity: String { Self.spanish[iata] ?? (city.isEmpty ? name : city) }

    /// Nombres en español de los destinos más habituales; el resto usa el original.
    private static let spanish: [String: String] = {
        let raw = """
        Londres LHR LGW STN LTN LCY|Nueva York JFK LGA|Nueva York (Newark) EWR|París CDG ORY|Ámsterdam AMS|Bruselas BRU|Fráncfort FRA|Múnich MUC|Berlín BER|Hamburgo HAM|\
        Colonia CGN|Viena VIE|Zúrich ZRH|Ginebra GVA|Basilea BSL|Roma FCO CIA|Milán MXP LIN|Venecia VCE|Nápoles NAP|Florencia FLR|Turín TRN|Bolonia BLQ|Lisboa LIS|Oporto OPO|\
        Atenas ATH|Estambul IST SAW|Praga PRG|Varsovia WAW WMI|Cracovia KRK|Budapest BUD|Bucarest OTP|Sofía SOF|Belgrado BEG|Copenhague CPH|Estocolmo ARN|Oslo OSL|Helsinki HEL|\
        Dublín DUB|Edimburgo EDI|Mánchester MAN|Moscú SVO DME VKO|Tokio HND NRT|Pekín PEK PKX|Shanghái PVG SHA|Seúl ICN GMP|Singapur SIN|Nueva Delhi DEL|Bombay BOM|Dubái DXB DWC|\
        Abu Dabi AUH|El Cairo CAI|Marrakech RAK|Casablanca CMN|Túnez TUN|Ciudad del Cabo CPT|Johannesburgo JNB|Los Ángeles LAX|San Francisco SFO|Filadelfia PHL|Washington IAD DCA|\
        Ciudad de México MEX NLU|La Habana HAV|Ciudad de Panamá PTY|São Paulo GRU CGH|Río de Janeiro GIG SDU|Marsella MRS|Niza NCE|Lyon LYS|Burdeos BOD|Toulouse TLS|Sídney SYD
        """
        var out: [String: String] = [:]
        for entry in raw.split(separator: "|") {
            var words = entry.split(separator: " ").map(String.init), codes: [String] = []
            while let last = words.last, last.count == 3, last == last.uppercased() { codes.append(words.removeLast()) }
            for c in codes { out[c] = words.joined(separator: " ") }
        }
        return out
    }()
}

/// Aeropuertos con código IATA (OurAirports, dominio público), incluidos en la app para que funcione sin conexión.
public final class AirportDatabase: Sendable {
    public static let shared = AirportDatabase()
    private let byIATA: [String: Airport]
    private let byICAO: [String: Airport]

    init() {
        let url = Bundle.module.url(forResource: "airports", withExtension: "tsv")!
        let text = try! String(contentsOf: url, encoding: .utf8)
        var iata: [String: Airport] = [:], icao: [String: Airport] = [:], zones: [String: TimeZone] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 8, let lat = Double(f[5]), let lon = Double(f[6]) else { continue }
            let zone = zones[f[7]] ?? TimeZone(identifier: f[7]) ?? .gmt
            zones[f[7]] = zone
            let a = Airport(iata: f[0], icao: f[1], name: f[2], city: f[3], countryCode: f[4],
                            coordinate: Coordinate(latitude: lat, longitude: lon), timeZone: zone)
            iata[a.iata] = a
            if !a.icao.isEmpty { icao[a.icao] = a }
        }
        byIATA = iata; byICAO = icao
    }

    public subscript(_ code: String) -> Airport? { byIATA[code.uppercased()] ?? byICAO[code.uppercased()] }

    public func search(_ query: String, limit: Int = 25) -> [Airport] {
        let q = Self.fold(query.trimmed)
        guard !q.isEmpty else { return [] }
        return byIATA.values.compactMap { a -> (Int, Airport)? in
            let city = Self.fold(a.displayCity), original = Self.fold(a.city), name = Self.fold(a.name)
            if a.iata.lowercased() == q { return (0, a) }
            if city.hasPrefix(q) || original.hasPrefix(q) { return (1, a) }
            if name.contains(q) || city.contains(q) { return (2, a) }
            return nil
        }
        .sorted { ($0.0, $0.1.iata) < ($1.0, $1.1.iata) }
        .prefix(limit).map(\.1)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
    }

    public func distanceKm(_ from: String, _ to: String) -> Double? {
        guard let a = self[from], let b = self[to] else { return nil }
        return Geo.distanceKm(a.coordinate, b.coordinate)
    }
}

public enum Borders {
    static let schengen: Set<String> = ["AT","BE","BG","CH","CZ","DE","DK","EE","ES","FI","FR","GR","HR","HU","IS","IT","LI","LT","LU","LV","MT","NL","NO","PL","PT","RO","SE","SI","SK"]

    /// ¿Hay control de pasaportes entre los dos países?
    public static func crossed(from a: String, to b: String) -> Bool {
        a != b && !(schengen.contains(a) && schengen.contains(b))
    }
}
