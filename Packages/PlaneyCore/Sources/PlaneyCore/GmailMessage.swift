import Foundation

/// Subconjunto de `users.messages.get?format=full` de la API de Gmail.
public struct GmailMessage: Decodable, Sendable {
    public struct Header: Decodable, Sendable { public let name: String, value: String }
    public struct Body: Decodable, Sendable { public let attachmentId: String?, data: String?, size: Int? }
    public struct Part: Decodable, Sendable {
        public let mimeType: String?, filename: String?
        public let headers: [Header]?
        public let body: Body?
        public let parts: [Part]?
    }
    public let id: String
    public let internalDate: String?
    public let payload: Part?

    public struct Attachment: Hashable, Sendable {
        public enum Kind: Sendable { case pdf, pkpass, image }
        public let id: String?
        public let inlineData: Data?
        public let filename: String
        public let kind: Kind
    }

    public var date: Date { Date(timeIntervalSince1970: (Double(internalDate ?? "") ?? 0) / 1000) }

    public var subject: String {
        payload?.headers?.first { $0.name.caseInsensitiveCompare("Subject") == .orderedSame }?.value ?? ""
    }

    private var allParts: [Part] {
        func walk(_ p: Part) -> [Part] { [p] + (p.parts ?? []).flatMap(walk) }
        return payload.map(walk) ?? []
    }

    private func text(_ mime: String) -> String {
        allParts.filter { $0.mimeType?.lowercased() == mime && ($0.filename ?? "").isEmpty }
            .compactMap { $0.body?.data.flatMap(Self.decodeBase64URL) }
            .map { String(decoding: $0, as: UTF8.self) }
            .joined(separator: "\n")
    }
    public var html: String { text("text/html") }
    public var plain: String { text("text/plain") }

    public var attachments: [Attachment] {
        allParts.compactMap { p in
            guard let name = p.filename?.nonEmpty, p.body?.attachmentId != nil || p.body?.data != nil else { return nil }
            let mime = p.mimeType?.lowercased() ?? "", ext = name.split(separator: ".").last?.lowercased() ?? ""
            let kind: Attachment.Kind
            if ext == "pkpass" || mime.contains("pkpass") { kind = .pkpass }
            else if ext == "pdf" || mime == "application/pdf" { kind = .pdf }
            // Los logotipos y píxeles de seguimiento son pequeños; un código legible no baja de unos 3 KB.
            else if mime.hasPrefix("image/"), (p.body?.size ?? 0) > 3_000 { kind = .image }
            else { return nil }
            return Attachment(id: p.body?.attachmentId, inlineData: p.body?.data.flatMap(Self.decodeBase64URL), filename: name, kind: kind)
        }
    }

    public static func decodeBase64URL(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        t = t.filter { $0 != "=" && !$0.isWhitespace }
        return Data(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4))
    }
}

public enum GmailQuery {
    /// Búsqueda amplia a propósito: el analizador descarta lo que no sea un vuelo.
    public static func flights(after: Date?) -> String {
        var q = """
        {filename:pkpass "boarding pass" "tarjeta de embarque" "cartão de embarque" "e-ticket" "billete electrónico" "bilhete eletrónico" \
        "flight confirmation" "confirmación de vuelo" "número de vuelo" "flight number" "número do voo" "vuelo" "voo" "itinerary" "itinerario"} \
        -in:spam -in:trash -category:promotions
        """
        // Un día de solape por si un correo entró mientras se sincronizaba; los repetidos se descartan por id.
        if let after { q += " after:\(Int(after.timeIntervalSince1970) - 86_400)" }
        return q
    }
}
