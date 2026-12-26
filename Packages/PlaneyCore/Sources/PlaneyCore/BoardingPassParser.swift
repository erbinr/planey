import Foundation

/// Tarjeta de embarque IATA BCBP (Resolución 792), el contenido del código QR/Aztec/PDF417.
public struct BoardingPassData: Hashable, Sendable {
    public struct Leg: Hashable, Sendable {
        public let confirmation: String
        public let from: String, to: String
        public let number: FlightNumber
        public let day: LocalDate
        public let cabinCode: String
        public let seat: String?
        public let sequence: String?
    }
    public let passenger: String
    public let legs: [Leg]
    public let raw: String

    public var drafts: [FlightDraft] {
        legs.map {
            FlightDraft(number: $0.number, from: $0.from, to: $0.to, day: $0.day, confirmation: $0.confirmation.nonEmpty,
                        passenger: passenger.nonEmpty, seat: $0.seat, cabin: Self.cabinName($0.cabinCode), source: .boardingPass)
        }
    }

    static func cabinName(_ code: String) -> String? {
        switch code {
        case "F", "A", "P": "Primera"
        case "J", "C", "D", "I", "Z": "Business"
        case "W": "Turista premium"
        case "": nil
        default: "Turista"
        }
    }
}

public enum BoardingPassParser {
    /// `reference`: fecha del correo o de hoy. El código trae día del año pero no el año, y se elige el más cercano.
    public static func parse(_ raw: String, reference: Date) -> BoardingPassData? {
        let c = Array(raw)
        guard c.count >= 58, c[0] == "M", let legCount = c[1].wholeNumberValue, (1...4).contains(legCount) else { return nil }

        func field(_ start: Int, _ length: Int) -> String {
            guard start < c.count else { return "" }
            return String(c[start..<min(c.count, start + length)]).trimmed
        }

        let ref = LocalDate(reference, in: .gmt)
        var legs: [BoardingPassData.Leg] = []
        var pos = 23
        var issued: LocalDate?
        for i in 0..<legCount {
            guard pos + 35 <= c.count,
                  let number = FlightNumber(carrier: field(pos + 13, 3), number: field(pos + 16, 5)),
                  let julian = Int(field(pos + 21, 3)) else { return nil }
            let from = field(pos + 7, 3).uppercased(), to = field(pos + 10, 3).uppercased()
            guard from.count == 3, to.count == 3 else { return nil }
            let size = Int(field(pos + 35, 2), radix: 16) ?? 0
            // Bloque condicional de la primera etapa: ">" versión tamaño … fecha de emisión (dígito de año + día).
            if i == 0, size >= 11, pos + 48 <= c.count, c[pos + 37] == ">",
               let digit = c[pos + 44].wholeNumberValue, let issueDay = Int(field(pos + 45, 3)) {
                // El año más reciente con ese dígito que no quede en el futuro.
                issued = ((ref.year - 9)...ref.year).reversed().lazy.filter { $0 % 10 == digit }
                    .compactMap { LocalDate(year: $0, dayOfYear: issueDay) }.first
            }
            guard let day = resolve(julian: julian, reference: ref, issued: issued) else { return nil }
            let seat = field(pos + 25, 4)
            legs.append(.init(confirmation: field(pos, 7), from: from, to: to, number: number, day: day,
                              cabinCode: field(pos + 24, 1),
                              seat: seat.contains(where: \.isLetter) && seat.contains(where: \.isNumber)
                                  ? String(seat.drop { $0 == "0" }) : nil,
                              sequence: String(field(pos + 29, 5).drop { $0 == "0" }).nonEmpty))
            pos += 37 + size
        }
        return BoardingPassData(passenger: prettyName(field(2, 20)), legs: legs, raw: raw)
    }

    private static func resolve(julian: Int, reference: LocalDate, issued: LocalDate?) -> LocalDate? {
        if let issued {
            // Se vuela el mismo día de la emisión o después; un día de margen por husos horarios.
            return [issued.year, issued.year + 1].compactMap { LocalDate(year: $0, dayOfYear: julian) }
                .first { $0 >= issued.adding(days: -1) }
        }
        let ref = reference.date(in: .gmt)
        return [reference.year - 1, reference.year, reference.year + 1].compactMap { LocalDate(year: $0, dayOfYear: julian) }
            .min { abs($0.date(in: .gmt).timeIntervalSince(ref)) < abs($1.date(in: .gmt).timeIntervalSince(ref)) }
    }

    static func prettyName(_ raw: String) -> String {
        let parts = raw.split(separator: "/", maxSplits: 1).map { String($0).trimmed }
        guard let last = parts.first else { return "" }
        let first = parts.count > 1 ? Rx(#"\s?(MR|MRS|MS|MISS|MSTR|DR)$"#).replace(in: parts[1], with: "") : ""
        return "\(first) \(last)".trimmed.capitalized
    }
}
