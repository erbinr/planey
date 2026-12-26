import Foundation

/// Extrae vuelos de un correo. Primero los datos estructurados de schema.org que incrustan las aerolíneas
/// (JSON-LD o microdatos) y, solo si no hay, el texto libre, cuyos resultados quedan pendientes de revisión.
public enum EmailFlightParser {
    public static func parse(html: String, plain: String, subject: String, date: Date,
                             airports: AirportDatabase = .shared) -> [FlightDraft] {
        let structured = jsonLD(html).flatMap { reservations(in: $0, airports) }
            + Microdata.items(in: html).flatMap { reservations(in: $0, airports) }
        if !structured.isEmpty { return FlightDraft.deduplicated(structured) }
        let body = plain.trimmed.count > 80 ? plain : HTMLText.strip(html)
        return FlightDraft.deduplicated(TextFlightParser.parse(subject + "\n" + body, reference: date, airports: airports))
    }

    // MARK: schema.org

    private static let script = Rx(#"<script[^>]*application/ld\+json[^>]*>(.*?)</script>"#, [.caseInsensitive, .dotMatchesLineSeparators])

    static func jsonLD(_ html: String) -> [Any] {
        script.matches(in: html).compactMap { m in
            let text = m[1]!.replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "").trimmed
            return try? JSONSerialization.jsonObject(with: Data(text.utf8))
        }
    }

    static func reservations(in node: Any, _ airports: AirportDatabase) -> [FlightDraft] {
        if let list = node as? [Any] { return list.flatMap { reservations(in: $0, airports) } }
        guard let obj = node as? [String: Any] else { return [] }
        if type(obj).contains("FlightReservation") {
            return dicts(obj["reservationFor"]).compactMap { draft(reservation: obj, flight: $0, airports) }
        }
        return obj.values.filter { $0 is [Any] || $0 is [String: Any] }.flatMap { reservations(in: $0, airports) }
    }

    private static func draft(reservation r: [String: Any], flight f: [String: Any], _ db: AirportDatabase) -> FlightDraft? {
        guard let from = code(f["departureAirport"]).flatMap({ db[$0] }),
              let to = code(f["arrivalAirport"]).flatMap({ db[$0] }),
              let rawNumber = string(f["flightNumber"]),
              let when = string(f["departureTime"]).flatMap({ FlexibleDate.parse($0, zone: from.timeZone) }) else { return nil }
        let airline = dicts(f["airline"]).first ?? dicts(f["provider"]).first ?? dicts(f["seller"]).first
        guard let number = FlightNumber(rawNumber)
                ?? string(airline?["iataCode"]).flatMap({ FlightNumber(carrier: $0, number: rawNumber) }) else { return nil }
        let seat = dicts(r["reservedTicket"]).first.flatMap { dicts($0["ticketedSeat"]).first }
        let status = (string(r["reservationStatus"]) ?? "").lowercased()
        return FlightDraft(
            number: number, from: from.iata, to: to.iata, day: when.day, departure: when.instant,
            arrival: string(f["arrivalTime"]).flatMap { FlexibleDate.parse($0, zone: to.timeZone)?.instant },
            confirmation: string(r["reservationNumber"]) ?? string(r["reservationId"]),
            passenger: dicts(r["underName"]).first.flatMap { string($0["name"]) },
            seat: string(r["airplaneSeat"]) ?? string(seat?["seatNumber"]),
            cabin: string(r["airplaneSeatClass"]) ?? dicts(r["airplaneSeatClass"]).first.flatMap { string($0["name"]) },
            cancelled: status.contains("cancel"), source: .emailStructured)
    }

    private static func type(_ o: [String: Any]) -> [String] {
        ((o["@type"] as? [String]) ?? [o["@type"] as? String ?? ""]).map { String($0.split(separator: "/").last ?? "") }
    }
    private static func dicts(_ v: Any?) -> [[String: Any]] {
        (v as? [String: Any]).map { [$0] } ?? (v as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }
    private static func string(_ v: Any?) -> String? {
        if let s = v as? String { return HTMLText.unescape(s).nonEmpty }
        if let n = v as? NSNumber { return n.stringValue }
        return (v as? [Any]).flatMap { string($0.first) }
    }
    private static func code(_ v: Any?) -> String? {
        dicts(v).first.flatMap { string($0["iataCode"]) } ?? string(v)
    }
}

/// Microdatos (`itemscope`/`itemprop`), el formato que usan muchos correos antiguos. Produce la misma forma que JSON-LD.
enum Microdata {
    private final class Node { var props: [String: Any] = [:] }
    private static let tag = Rx(#"<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:[^>"']|"[^"]*"|'[^']*')*)>"#)
    private static let attr = Rx(#"([a-zA-Z-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?"#)
    private static let voids: Set<String> = ["area", "base", "br", "col", "hr", "img", "input", "link", "meta", "source", "wbr"]

    static func items(in html: String) -> [Any] {
        guard html.range(of: "FlightReservation") != nil, html.range(of: "itemscope", options: .caseInsensitive) != nil else { return [] }
        let ns = html as NSString
        var roots: [Node] = []
        var scopes: [Node] = []
        var stack: [(name: String, scope: Node?, prop: String?, parent: Node?, textStart: Int)] = []

        func add(_ value: Any, _ prop: String, to node: Node?) {
            guard let node, !prop.isEmpty else { return }
            for p in prop.split(separator: " ").map(String.init) {
                if let old = node.props[p] { node.props[p] = ((old as? [Any]) ?? [old]) + [value] } else { node.props[p] = value }
            }
        }

        for m in tag.matches(in: html) {
            let name = m[2]!.lowercased()
            if m[1] == "/" {
                guard let i = stack.lastIndex(where: { $0.name == name }) else { continue }
                for open in stack[i...].reversed() {
                    if let scope = open.scope {
                        scopes.removeLast()
                        if let p = open.prop, let parent = open.parent { add(scope.props, p, to: parent) } else { roots.append(scope) }
                    } else if let p = open.prop {
                        let text = ns.substring(with: NSRange(location: open.textStart, length: m.range.location - open.textStart))
                        add(HTMLText.strip(text).trimmed, p, to: open.parent)
                    }
                }
                stack.removeSubrange(i...)
                continue
            }
            var attrs: [String: String] = [:]
            for a in attr.matches(in: m[3]!) { attrs[a[1]!.lowercased()] = a[2] ?? a[3] ?? a[4] ?? "" }
            let prop = attrs["itemprop"], parent = scopes.last
            let isVoid = voids.contains(name) || m[3]!.hasSuffix("/")
            if attrs["itemscope"] != nil, !isVoid {
                let node = Node()
                node.props["@type"] = attrs["itemtype"] ?? ""
                scopes.append(node)
                stack.append((name, node, prop, parent, 0))
            } else if let prop, let value = attrs["content"] ?? attrs["datetime"] ?? attrs["href"] ?? attrs["src"] {
                add(value, prop, to: parent)
                if !isVoid { stack.append((name, nil, nil, nil, 0)) }
            } else if !isVoid {
                stack.append((name, nil, prop, parent, m.range.location + m.range.length))
            }
        }
        return roots.map(\.props)
    }
}

enum HTMLText {
    private static let hidden = Rx(#"<(script|style|head)\b.*?</\1>|<!--.*?-->"#, [.caseInsensitive, .dotMatchesLineSeparators])
    private static let breaks = Rx(#"</?(br|p|div|tr|table|h[1-6]|li)\b[^>]*>"#, .caseInsensitive)
    private static let tags = Rx(#"<[^>]+>"#)
    private static let spaces = Rx(#"[ \t\x{00A0}]+"#)
    private static let numeric = Rx(#"&#(x?)([0-9a-fA-F]+);"#)
    private static let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'",
                                   "&aacute;": "á", "&eacute;": "é", "&iacute;": "í", "&oacute;": "ó", "&uacute;": "ú",
                                   "&ntilde;": "ñ", "&ccedil;": "ç", "&atilde;": "ã", "&otilde;": "õ", "&rarr;": "→", "&ndash;": "–"]

    static func strip(_ html: String) -> String {
        var t = hidden.replace(in: html, with: " ")
        t = breaks.replace(in: t, with: "\n")
        t = tags.replace(in: t, with: " ")
        return spaces.replace(in: unescape(t), with: " ")
    }

    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var t = s
        for m in numeric.matches(in: s) {
            if let v = UInt32(m[2]!, radix: m[1]!.isEmpty ? 10 : 16), let u = Unicode.Scalar(v) {
                t = t.replacingOccurrences(of: m[0]!, with: String(Character(u)))
            }
        }
        // &amp; al final para no desescapar dos veces.
        for (k, v) in entities where k != "&amp;" { t = t.replacingOccurrences(of: k, with: v) }
        return t.replacingOccurrences(of: "&amp;", with: "&")
    }
}
