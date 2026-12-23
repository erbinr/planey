import Foundation

/// Lectura de texto libre (cuerpo del correo o PDF). Exige aerolínea conocida, dos aeropuertos reales y una fecha
/// cerca del número de vuelo: prefiere perder un vuelo dudoso a inventarse uno.
public enum TextFlightParser {
    private static let flight = Rx(#"(?<![A-Z0-9])([A-Z][A-Z0-9]|[0-9][A-Z])[ \-]?(\d{2,4})(?![0-9A-Z])"#)
    private static let code = Rx(#"(?<![A-Z0-9])([A-Z]{3})(?![A-Z0-9])"#)
    private static let time = Rx(#"(?<![\d:])([01]?\d|2[0-3])[:h]([0-5]\d)(?!\d)\s*([AaPp]\.?[Mm])?"#)
    private static let iso = Rx(#"(?<!\d)(20\d{2})-(\d{2})-(\d{2})(?!\d)"#)
    private static let numeric = Rx(#"(?<!\d)(\d{1,2})[/.](\d{1,2})[/.](20\d{2}|\d{2})(?!\d)"#)
    private static let dayMonth = Rx(#"(?<!\d)(\d{1,2})(?:st|nd|rd|th|º)?[ \-]?(?:de |of )?([A-Za-zçÇéûäÉ]{3,10})\.?,?(?:[ \-]?(?:de |del )?(20\d{2}|\d{2}(?![\d:h])))?"#)
    private static let monthDay = Rx(#"(?<![A-Za-z])([A-Za-z]{3,9})\.? (\d{1,2})(?:st|nd|rd|th)?,? (20\d{2})"#)
    private static let pnr = Rx(#"(?:localizador|c[oó]digo de reserva|reserva|booking (?:reference|code)|confirmation (?:code|number)|record locator|PNR)\W{1,6}([A-Z0-9]{6})(?![A-Za-z0-9])"#, .caseInsensitive)
    /// Siglas de tres letras que también son códigos IATA pero casi nunca lo son en un correo.
    private static let stopwords: Set<String> = ["THE", "AND", "FOR", "YOU", "PDF", "EUR", "USD", "GBP", "VAT", "IVA", "NIF", "PNR", "REF", "DNI",
        "LUN", "MAR", "MIE", "JUE", "VIE", "SAB", "DOM", "MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN", "SEG", "TER", "QUA", "QUI", "SEX",
        "JAN", "ENE", "FEB", "FEV", "APR", "ABR", "MAY", "MAI", "JUN", "JUL", "AUG", "AGO", "SEP", "SET", "OCT", "OUT", "NOV", "DEC", "DIC", "DEZ",
        "NEW", "ALL", "NOT", "ARE", "CAN", "OUR", "SMS", "APP", "FAQ", "WEB", "URL", "UTC", "GMT", "CET", "TAP", "KLM", "SAS", "LOS", "LAS", "DEL", "POR", "CON", "UNA", "NON", "VIA"]

    static let months: [String: Int] = {
        let table = [["jan", "ene", "gen", "janv"], ["feb", "fev", "fév"], ["mar", "mär"], ["apr", "abr", "avr"], ["may", "mai", "mag"], ["jun", "giu", "juin"],
                     ["jul", "lug", "juil"], ["aug", "ago", "aoû"], ["sep", "set"], ["oct", "out", "okt", "ott"], ["nov"], ["dec", "dic", "dez", "déc"]]
        var out: [String: Int] = [:]
        for (i, names) in table.enumerated() { for n in names { out[n] = i + 1 } }
        return out
    }()
    /// Palabras reales que empiezan como un mes y suelen ir junto a números.
    private static let falseMonths: Set<String> = ["market", "marketing", "maximum", "mayor", "major", "margen", "general", "outros", "seat", "setup", "separate", "decimal", "settings"]

    private struct Found<T> { let value: T, at: Int, end: Int }

    public static func parse(_ text: String, reference: Date, airports: AirportDatabase = .shared) -> [FlightDraft] {
        let text = text.count > 60_000 ? String(text.prefix(60_000)) : text
        let flights = flight.matches(in: text).compactMap { m -> Found<FlightNumber>? in
            guard Airlines.name(m[1]!) != nil, let n = FlightNumber(carrier: m[1]!, number: m[2]!) else { return nil }
            return Found(value: n, at: m.range.location, end: NSMaxRange(m.range))
        }
        guard !flights.isEmpty else { return [] }
        let codes = code.matches(in: text).compactMap { m -> Found<Airport>? in
            guard !stopwords.contains(m[1]!), let a = airports[m[1]!] else { return nil }
            return Found(value: a, at: m.range.location, end: NSMaxRange(m.range))
        }
        let days = findDays(text, reference: LocalDate(reference, in: .gmt))
        let times = time.matches(in: text).map { m -> Found<(Int, Int)> in
            var h = Int(m[1]!)!
            if let ap = m[3]?.lowercased() { h = h % 12 + (ap.hasPrefix("p") ? 12 : 0) }
            return Found(value: (h, Int(m[2]!)!), at: m.range.location, end: NSMaxRange(m.range))
        }
        let locator = pnr.first(in: text)?[1].flatMap { $0.contains(where: \.isUppercase) ? $0 : nil }

        return flights.enumerated().compactMap { i, f in
            // El bloque de un vuelo no invade el del siguiente ni el del anterior.
            let lower = max(f.at - 350, i > 0 ? flights[i - 1].end : 0)
            let upper = min(f.end + 450, i + 1 < flights.count ? flights[i + 1].at : .max)
            func near<T>(_ list: [Found<T>]) -> [Found<T>] { list.filter { $0.at >= lower && $0.end <= upper } }
            func distance<T>(_ x: Found<T>) -> Int { x.at >= f.end ? x.at - f.end : f.at - x.end }

            guard let pair = route(near(codes), distance: { distance($0) }) else { return nil }
            guard let day = near(days).min(by: { distance($0) < distance($1) }) else { return nil }
            var draft = FlightDraft(number: f.value, from: pair.0.iata, to: pair.1.iata, day: day.value, confirmation: locator, source: .emailText)
            let clock = near(times)
            if let start = clock.firstIndex(where: { $0.at > f.end }) ?? clock.indices.first {
                draft.departure = day.value.date(hour: clock[start].value.0, minute: clock[start].value.1, in: pair.0.timeZone)
                if start + 1 < clock.count {
                    var arrival = day.value.date(hour: clock[start + 1].value.0, minute: clock[start + 1].value.1, in: pair.1.timeZone)
                    if arrival <= draft.departure! { arrival += 86_400 }
                    // Si la duración no cuadra con la distancia, la segunda hora era otra cosa (embarque, check-in…).
                    let hours = arrival.timeIntervalSince(draft.departure!) / 3600
                    let expected = FlightMath.estimatedDuration(km: Geo.distanceKm(pair.0.coordinate, pair.1.coordinate)) / 3600
                    if hours > expected * 0.6, hours < expected * 1.6 + 1 { draft.arrival = arrival }
                }
            }
            return draft
        }
    }

    /// Dos códigos seguidos y distintos, los más próximos al número de vuelo.
    private static func route(_ codes: [Found<Airport>], distance: (Found<Airport>) -> Int) -> (Airport, Airport)? {
        zip(codes, codes.dropFirst())
            .filter { $0.value.iata != $1.value.iata && $1.at - $0.end < 200 }
            .min { distance($0.0) + distance($0.1) < distance($1.0) + distance($1.1) }
            .map { ($0.0.value, $0.1.value) }
    }

    private static func findDays(_ text: String, reference: LocalDate) -> [Found<LocalDate>] {
        var out: [Found<LocalDate>] = []
        func add(_ d: LocalDate?, _ m: Rx.Match) {
            guard let d, !out.contains(where: { $0.at < NSMaxRange(m.range) && m.range.location < $0.end }) else { return }
            out.append(Found(value: d, at: m.range.location, end: NSMaxRange(m.range)))
        }
        func year(_ s: String) -> Int { let y = Int(s)!; return y < 100 ? 2000 + y : y }
        func month(_ s: String) -> Int? {
            let l = s.lowercased()
            guard !falseMonths.contains(l) else { return nil }
            return months[String(l.prefix(4))] ?? months[String(l.prefix(3))]
        }
        for m in iso.matches(in: text) { add(LocalDate(year: Int(m[1]!)!, month: Int(m[2]!)!, day: Int(m[3]!)!), m) }
        for m in numeric.matches(in: text) {
            // Formato europeo; si el "mes" pasa de 12 solo puede ser el estadounidense.
            let a = Int(m[1]!)!, b = Int(m[2]!)!, y = year(m[3]!)
            add(b > 12 ? LocalDate(year: y, month: a, day: b) : LocalDate(year: y, month: b, day: a), m)
        }
        for m in monthDay.matches(in: text) {
            if let mo = month(m[1]!) { add(LocalDate(year: Int(m[3]!)!, month: mo, day: Int(m[2]!)!), m) }
        }
        for m in dayMonth.matches(in: text) {
            guard let mo = month(m[2]!), let d = Int(m[1]!) else { continue }
            if let y = m[3] { add(LocalDate(year: year(y), month: mo, day: d), m) } else {
                // Sin año: el primer día posible desde la fecha del correo.
                let candidates = [reference.year, reference.year + 1].compactMap { LocalDate(year: $0, month: mo, day: d) }
                add(candidates.first { $0 >= reference.adding(days: -2) } ?? candidates.first, m)
            }
        }
        return out
    }
}

public enum FlightMath {
    /// Duración puerta a puerta aproximada cuando no hay horarios: rodaje más crucero.
    public static func estimatedDuration(km: Double) -> TimeInterval { (0.55 + km / 830) * 3600 }
}
