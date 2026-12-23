import Foundation

/// Aerolíneas de pasajeros por código IATA. Además de dar nombre, filtra falsos positivos al leer texto libre.
public enum Airlines {
    public static func name(_ code: String) -> String? { names[code.uppercased()] }

    static let names: [String: String] = {
        let raw = """
        A3 Aegean|A5 Hop!|A9 Georgian Airways|AA American Airlines|AC Air Canada|AD Azul|AF Air France|AH Air Algérie|AI Air India|AK AirAsia|AM Aeroméxico|AR Aerolíneas Argentinas|AS Alaska Airlines|AT Royal Air Maroc|AV Avianca|AY Finnair|AZ ITA Airways|B6 JetBlue|BA British Airways|BF French bee|BG Biman|BI Royal Brunei|BR EVA Air|BT airBaltic|BW Caribbean Airlines|CA Air China|CI China Airlines|CM Copa Airlines|CX Cathay Pacific|CZ China Southern|DE Condor|DL Delta|DS easyJet Switzerland|DY Norwegian|D8 Norwegian Sweden|E9 Iberojet|EC easyJet Europe|EI Aer Lingus|EK Emirates|EN Air Dolomiti|ET Ethiopian Airlines|EW Eurowings|EY Etihad Airways|F9 Frontier|FB Bulgaria Air|FI Icelandair|FJ Fiji Airways|FR Ryanair|FZ flydubai|G3 GOL|G9 Air Arabia|GA Garuda Indonesia|GF Gulf Air|GK Jetstar Japan|H2 SKY Airline|HA Hawaiian Airlines|HO Juneyao Air|HU Hainan Airlines|HV Transavia|HX Hong Kong Airlines|HY Uzbekistan Airways|I2 Iberia Express|IB Iberia|6E IndiGo|J2 Azerbaijan Airlines|JA JetSMART|JL Japan Airlines|JQ Jetstar|JU Air Serbia|KC Air Astana|KE Korean Air|KL KLM|KM KM Malta Airlines|KQ Kenya Airways|KU Kuwait Airways|LA LATAM|LG Luxair|LH Lufthansa|LO LOT|LS Jet2|LX SWISS|LY El Al|ME Middle East Airlines|MH Malaysia Airlines|MK Air Mauritius|MS EgyptAir|MU China Eastern|NH ANA|NK Spirit|NT Binter Canarias|NZ Air New Zealand|OA Olympic Air|OK Czech Airlines|OS Austrian|OU Croatia Airlines|OZ Asiana Airlines|PC Pegasus|PD Porter Airlines|PG Bangkok Airways|PK Pakistan International|PR Philippine Airlines|PS Ukraine International|PU Plus Ultra|QF Qantas|QR Qatar Airways|QS Smartwings|RC Atlantic Airways|RJ Royal Jordanian|RO TAROM|S4 Azores Airlines|SA South African Airways|SK SAS|SN Brussels Airlines|SP SATA Air Açores|SQ Singapore Airlines|SU Aeroflot|SV Saudia|TG Thai Airways|TK Turkish Airlines|TN Air Tahiti Nui|TO Transavia France|TP TAP Air Portugal|TR Scoot|TS Air Transat|TU Tunisair|U2 easyJet|UA United|UL SriLankan Airlines|UX Air Europa|V7 Volotea|VA Virgin Australia|VB VivaAerobus|VF AJet|VN Vietnam Airlines|VS Virgin Atlantic|VT Air Tahiti|VY Vueling|W4 Wizz Air Malta|W6 Wizz Air|W9 Wizz Air UK|WF Widerøe|WK Edelweiss|WN Southwest|WS WestJet|WY Oman Air|X3 TUI fly|XQ SunExpress|Y4 Volaris|YW Air Nostrum|ZB Air Albania|5J Cebu Pacific|7C Jeju Air|3O Air Arabia Maroc|2W World2Fly|0B Blue Air
        """
        var out: [String: String] = [:]
        for item in raw.split(separator: "|") {
            let s = String(item).trimmed
            out[String(s.prefix(2))] = String(s.dropFirst(3))
        }
        return out
    }()
}

public struct FlightNumber: Codable, Hashable, Sendable, CustomStringConvertible {
    public let carrier: String
    public let number: Int
    public let suffix: String

    public init?(carrier: String, number: String) {
        let c = carrier.trimmed.uppercased(), n = number.trimmed.uppercased()
        let digits = n.prefix { $0.isASCII && $0.isNumber }
        guard (2...3).contains(c.count), c.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              (1...4).contains(digits.drop { $0 == "0" }.count), let value = Int(digits), value > 0 else { return nil }
        self.carrier = c; self.number = value
        suffix = String(n.dropFirst(digits.count).prefix { $0.isASCII && $0.isLetter }.prefix(1))
    }

    private static let rx = Rx(#"^\s*([A-Z][A-Z0-9]|[0-9][A-Z])\s*-?\s*(\d{1,5}[A-Z]?)\s*$"#, .caseInsensitive)

    /// "IB 3166", "ib3166", "U2-7601"…
    public init?(_ text: String) {
        guard let m = Self.rx.first(in: text) else { return nil }
        self.init(carrier: m[1]!, number: m[2]!)
    }

    public var description: String { "\(carrier)\(number)\(suffix)" }
    public var spaced: String { "\(carrier) \(number)\(suffix)" }
}
