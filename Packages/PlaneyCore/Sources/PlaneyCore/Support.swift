import Foundation

/// Envoltorio mínimo de NSRegularExpression: rápido con correos largos y disponible en todas las plataformas.
struct Rx {
    private let regex: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        // Los patrones son constantes del código; un error aquí es un fallo de programación.
        regex = try! NSRegularExpression(pattern: pattern, options: options)
    }

    struct Match {
        let range: NSRange
        let groups: [String?]
        subscript(_ i: Int) -> String? { groups[i] }
    }

    func matches(in text: String) -> [Match] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            Match(range: m.range, groups: (0..<m.numberOfRanges).map {
                let r = m.range(at: $0)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            })
        }
    }

    func first(in text: String) -> Match? { matches(in: text).first }

    func replace(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonEmpty: String? { trimmed.isEmpty ? nil : trimmed }
}

/// Fecha de calendario sin zona horaria: la que aparece impresa en el billete.
public struct LocalDate: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let year: Int, month: Int, day: Int

    public init?(year: Int, month: Int, day: Int) {
        guard (1950...2100).contains(year), (1...12).contains(month), day >= 1 else { return nil }
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day <= lengths[month - 1] else { return nil }
        self.year = year; self.month = month; self.day = day
    }

    public init(_ date: Date, in zone: TimeZone) {
        let c = Calendar.gregorian(zone).dateComponents([.year, .month, .day], from: date)
        year = c.year!; month = c.month!; day = c.day!
    }

    /// Día juliano (1–366) de las tarjetas de embarque IATA.
    public init?(year: Int, dayOfYear: Int) {
        guard (1...366).contains(dayOfYear), let first = LocalDate(year: year, month: 1, day: 1) else { return nil }
        let date = LocalDate(first.date(in: .gmt).addingTimeInterval(Double(dayOfYear - 1) * 86_400), in: .gmt)
        guard date.year == year else { return nil }
        self = date
    }

    public init?(iso: String) {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        self.init(year: p[0], month: p[1], day: p[2])
    }

    public func date(hour: Int = 0, minute: Int = 0, in zone: TimeZone) -> Date {
        Calendar.gregorian(zone).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    public func adding(days: Int) -> LocalDate {
        LocalDate(date(hour: 12, in: .gmt).addingTimeInterval(Double(days) * 86_400), in: .gmt)
    }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    public static func < (a: LocalDate, b: LocalDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}

extension Calendar {
    static func gregorian(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }
}

extension TimeZone {
    static let gmt = TimeZone(secondsFromGMT: 0)!
}

public enum FlexibleDate {
    private static let rx = Rx(#"^\s*(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?\s*(Z|[+-]\d{2}:?\d{2})?)?\s*$"#)

    public struct Value: Equatable, Sendable {
        public let day: LocalDate
        /// `nil` si el texto solo traía la fecha.
        public let instant: Date?
    }

    /// ISO 8601 tolerante. Sin desfase explícito se interpreta en `zone` (la del aeropuerto).
    public static func parse(_ text: String, zone: TimeZone) -> Value? {
        guard let m = rx.first(in: text),
              let day = LocalDate(year: Int(m[1]!)!, month: Int(m[2]!)!, day: Int(m[3]!)!) else { return nil }
        guard let h = m[4].flatMap({ Int($0) }), let min = m[5].flatMap({ Int($0) }), h < 24, min < 60 else {
            return Value(day: day, instant: nil)
        }
        var source = zone
        if let off = m[7] {
            if off == "Z" { source = .gmt } else {
                let digits = off.dropFirst().filter(\.isNumber)
                let secs = Int(digits.prefix(2))! * 3600 + Int(digits.suffix(2))! * 60
                source = TimeZone(secondsFromGMT: off.hasPrefix("-") ? -secs : secs) ?? .gmt
            }
        }
        let date = day.date(hour: h, minute: min, in: source).addingTimeInterval(Double(m[6].flatMap { Int($0) } ?? 0))
        return Value(day: LocalDate(date, in: zone), instant: date)
    }
}
