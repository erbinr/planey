import Compression
import Foundation
import PDFKit
import PlaneyCore
import UIKit
import Vision

struct ScannedPass {
    let data: BoardingPassData
    let format: BarcodeFormat
    let original: Data?
    let originalName: String?
}

/// Lee tarjetas de embarque de PDF, imagen o Wallet. Todo ocurre en el dispositivo.
enum PassImporter {
    static func scan(_ data: Data, name: String, kind: GmailMessage.Attachment.Kind, reference: Date) -> [ScannedPass] {
        let codes: [(String, BarcodeFormat)]
        switch kind {
        case .pkpass:
            codes = PassArchive.barcode(in: data, inflate: inflate).map { [($0.message, $0.format)] } ?? []
        case .pdf:
            guard let doc = PDFDocument(data: data), !doc.isLocked else { return [] }
            codes = (0..<min(doc.pageCount, 12)).flatMap { i -> [(String, BarcodeFormat)] in
                autoreleasepool { doc.page(at: i).flatMap(render).map(barcodes) ?? [] }
            }
        case .image:
            codes = UIImage(data: data)?.cgImage.map(barcodes) ?? []
        }
        var seen = Set<String>()
        return codes.compactMap { payload, format in
            guard seen.insert(payload).inserted, let p = BoardingPassParser.parse(payload, reference: reference) else { return nil }
            return ScannedPass(data: p, format: format, original: data, originalName: name)
        }
    }

    static func kind(of url: URL) -> GmailMessage.Attachment.Kind {
        switch url.pathExtension.lowercased() { case "pdf": .pdf; case "pkpass": .pkpass; default: .image }
    }

    static func pdfText(_ data: Data) -> String {
        guard let doc = PDFDocument(data: data), !doc.isLocked else { return "" }
        return (0..<min(doc.pageCount, 12)).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        let longest = max(box.width, box.height)
        guard longest > 0 else { return nil }
        // Unos 2400 px de lado largo: suficiente para los Aztec pequeños sin disparar la memoria.
        let scale = 2400 / longest
        return page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox).cgImage
    }

    static func barcodes(_ image: CGImage) -> [(String, BarcodeFormat)] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.aztec, .qr, .pdf417, .dataMatrix, .code128]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { r in
            guard let s = r.payloadStringValue, let f = BarcodeFormat(vision: r.symbology) else { return nil }
            return (s, f)
        }
    }

    private static func inflate(_ data: Data, size: Int) -> Data? {
        guard size > 0 else { return nil }
        var out = [UInt8](repeating: 0, count: size)
        let n = data.withUnsafeBytes { src in
            compression_decode_buffer(&out, size, src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
        }
        return n == size ? Data(out) : nil
    }
}

extension BarcodeFormat {
    init?(vision: VNBarcodeSymbology) {
        switch vision {
        case .aztec: self = .aztec
        case .qr: self = .qr
        case .pdf417: self = .pdf417
        case .code128: self = .code128
        case .dataMatrix: self = .dataMatrix
        default: return nil
        }
    }

    /// Redibuja el código a partir de su contenido: nítido a cualquier tamaño y sin conexión.
    func image(_ payload: String) -> UIImage? {
        let name: String
        switch self {
        case .aztec: name = "CIAztecCodeGenerator"
        case .qr: name = "CIQRCodeGenerator"
        case .pdf417: name = "CIPDF417BarcodeGenerator"
        case .code128: name = "CICode128BarcodeGenerator"
        case .dataMatrix: return nil // Core Image no lo genera; se muestra el archivo original.
        }
        guard let message = payload.data(using: .isoLatin1) ?? payload.data(using: .utf8), let filter = CIFilter(name: name) else { return nil }
        filter.setValue(message, forKey: "inputMessage")
        guard let output = filter.outputImage?.transformed(by: .init(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
