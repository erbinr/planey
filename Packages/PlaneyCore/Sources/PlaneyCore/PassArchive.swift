import Foundation

/// Lee `pass.json` de un .pkpass (un ZIP). PassKit no expone el contenido del código de barras, y sin él no hay tarjeta sin conexión.
public enum PassArchive {
    public struct Barcode: Hashable, Sendable {
        public let message: String
        public let format: BarcodeFormat
    }

    /// `inflate` recibe un flujo DEFLATE sin cabecera y el tamaño final (en iOS, `Compression`).
    public static func barcode(in zip: Data, inflate: (Data, Int) -> Data?) -> Barcode? {
        guard let json = file("pass.json", in: zip, inflate: inflate),
              let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        let codes = (obj["barcodes"] as? [[String: Any]] ?? []) + [obj["barcode"] as? [String: Any]].compactMap { $0 }
        return codes.lazy.compactMap { b in
            guard let message = b["message"] as? String, let format = BarcodeFormat(passKit: b["format"] as? String ?? "") else { return nil }
            return Barcode(message: message, format: format)
        }.first
    }

    static func file(_ name: String, in zip: Data, inflate: (Data, Int) -> Data?) -> Data? {
        let b = [UInt8](zip)
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard b.count > 22, let end = stride(from: b.count - 22, through: max(0, b.count - 65_557), by: -1)
            .first(where: { u32($0) == 0x0605_4b50 }) else { return nil }
        var p = u32(end + 16)
        for _ in 0..<u16(end + 10) {
            guard p + 46 <= b.count, u32(p) == 0x0201_4b50 else { return nil }
            let nameLength = u16(p + 28)
            guard p + 46 + nameLength <= b.count else { return nil }
            if String(decoding: b[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self) == name {
                let method = u16(p + 10), packed = u32(p + 20), size = u32(p + 24), local = u32(p + 42)
                let start = local + 30 + u16(local + 26) + u16(local + 28)
                // Un pass.json real ocupa pocos KB: un tamaño enorme es un archivo corrupto o malicioso.
                guard start + packed <= b.count, size < 5_000_000 else { return nil }
                let data = Data(b[start..<(start + packed)])
                return method == 0 ? data : method == 8 ? inflate(data, size) : nil
            }
            p += 46 + nameLength + u16(p + 30) + u16(p + 32)
        }
        return nil
    }
}

public enum BarcodeFormat: String, Codable, Sendable {
    case qr, aztec, pdf417, code128, dataMatrix

    public init?(passKit: String) {
        switch passKit {
        case "PKBarcodeFormatQR": self = .qr
        case "PKBarcodeFormatAztec": self = .aztec
        case "PKBarcodeFormatPDF417": self = .pdf417
        case "PKBarcodeFormatCode128": self = .code128
        default: return nil
        }
    }
}
