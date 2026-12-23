import XCTest
@testable import PlaneyCore

func utc(_ s: String) -> Date { FlexibleDate.parse(s, zone: .gmt)!.instant! }

final class BoardingPassTests: XCTestCase {
    // Ejemplo de la guía de implementación BCBP de IATA (una etapa, con bloque condicional).
    let single = "M1DESMARAIS/LUC       EABC123 YULFRAAC 0834 226F001A0025 100"

    func testSingleLeg() throws {
        let p = try XCTUnwrap(BoardingPassParser.parse(single, reference: utc("2026-08-01 00:00Z")))
        let leg = try XCTUnwrap(p.legs.first)
        XCTAssertEqual(p.passenger, "Luc Desmarais")
        XCTAssertEqual([leg.confirmation, leg.from, leg.to, leg.number.description, leg.seat], ["ABC123", "YUL", "FRA", "AC834", "1A"])
        XCTAssertEqual(leg.sequence, "25")
        XCTAssertEqual(leg.day.description, "2026-08-14")
    }

    func testYearRollover() throws {
        let raw = single.replacingOccurrences(of: "226F", with: "003F")
        XCTAssertEqual(BoardingPassParser.parse(raw, reference: utc("2026-12-30 00:00Z"))?.legs.first?.day.description, "2027-01-03")
    }

    func testIssueDateFixesYearOfOldPass() throws {
        // Emitida el día 225 de un año acabado en 3, leída en 2026.
        let raw = String(single.dropLast(2)) + "0C" + ">60B1WW3225B"
        let leg = try XCTUnwrap(BoardingPassParser.parse(raw, reference: utc("2026-08-01 00:00Z"))?.legs.first)
        XCTAssertEqual(leg.day.description, "2023-08-14")
    }

    func testTwoLegs() throws {
        let second = "DEF456 FRAGVALH 3664 227C012C0002 100"
        let p = try XCTUnwrap(BoardingPassParser.parse("M2" + single.dropFirst(2) + second, reference: utc("2026-08-01 00:00Z")))
        XCTAssertEqual(p.drafts.map(\.key), ["AC834|2026-08-14|YUL", "LH3664|2026-08-15|FRA"])
        XCTAssertEqual(p.legs[1].seat, "12C")
    }

    func testRejectsOtherBarcodes() {
        for s in ["", "https://example.com", "M1", String(repeating: "M", count: 80), "M1" + String(repeating: "ñ", count: 90)] {
            XCTAssertNil(BoardingPassParser.parse(s, reference: .now))
        }
    }
}

final class EmailTests: XCTestCase {
    let mail = utc("2026-02-20 10:00Z")

    func parse(_ html: String = "", plain: String = "", subject: String = "") -> [FlightDraft] {
        EmailFlightParser.parse(html: html, plain: plain, subject: subject, date: mail)
    }

    func testJSONLD() throws {
        let html = """
        <html><script type="application/ld+json">[{"@context":"http://schema.org","@type":"FlightReservation","reservationNumber":"RXJ34P",
        "reservationStatus":"http://schema.org/Confirmed","underName":{"@type":"Person","name":"Eva Green"},"airplaneSeat":"9A",
        "reservationFor":{"@type":"Flight","flightNumber":"3166","airline":{"@type":"Airline","name":"Iberia","iataCode":"IB"},
        "departureAirport":{"@type":"Airport","iataCode":"MAD"},"departureTime":"2026-03-04T20:15:00+01:00",
        "arrivalAirport":{"@type":"Airport","iataCode":"LHR"},"arrivalTime":"2026-03-04T21:45:00"}}]</script></html>
        """
        let d = try XCTUnwrap(parse(html).first)
        XCTAssertEqual(d.key, "IB3166|2026-03-04|MAD")
        XCTAssertEqual(d.departure, utc("2026-03-04 19:15Z"))
        XCTAssertEqual(d.arrival, utc("2026-03-04 21:45Z"), "Sin desfase, la hora es la local del destino")
        XCTAssertEqual([d.confirmation, d.passenger, d.seat], ["RXJ34P", "Eva Green", "9A"])
        XCTAssertFalse(d.needsReview); XCTAssertFalse(d.cancelled)
    }

    func testCancelledAndGraph() {
        let html = """
        <script type='application/ld+json'>{"@graph":[{"@type":"FlightReservation","reservationStatus":"ReservationCancelled","reservationFor":
        {"flightNumber":"TP1024","departureAirport":{"iataCode":"LIS"},"arrivalAirport":{"iataCode":"MAD"},"departureTime":"2026-03-04T08:00"}}]}</script>
        """
        XCTAssertEqual(parse(html).map(\.cancelled), [true])
    }

    func testMicrodata() throws {
        let html = """
        <div itemscope itemtype="http://schema.org/FlightReservation"><meta itemprop="reservationNumber" content="ZX81QL"/>
        <div itemprop="underName" itemscope itemtype="http://schema.org/Person"><meta itemprop="name" content="Ana Gil"></div>
        <div itemprop="reservationFor" itemscope itemtype="http://schema.org/Flight"><meta itemprop="flightNumber" content="8765">
        <div itemprop="airline" itemscope itemtype="http://schema.org/Airline"><span itemprop="iataCode">VY</span></div>
        <div itemprop="departureAirport" itemscope itemtype="http://schema.org/Airport"><meta itemprop="iataCode" content="BCN"/></div>
        <time itemprop="departureTime" datetime="2026-07-10T07:05:00+02:00">7:05</time>
        <div itemprop="arrivalAirport" itemscope itemtype="http://schema.org/Airport"><meta itemprop="iataCode" content="OPO"/></div>
        <meta itemprop="arrivalTime" content="2026-07-10T08:00:00+01:00"></div></div>
        """
        let d = try XCTUnwrap(parse(html).first)
        XCTAssertEqual(d.key, "VY8765|2026-07-10|BCN")
        XCTAssertEqual([d.to, d.confirmation, d.passenger], ["OPO", "ZX81QL", "Ana Gil"])
        XCTAssertEqual(d.arrival, utc("2026-07-10 07:00Z"))
    }

    func testSpanishTextRoundTrip() throws {
        let text = """
        ¡Gracias por tu compra! Código de reserva: K7PL2M. Estos son los datos de tu viaje con nosotros:
        Ida · jueves 12 de marzo de 2026
        Vuelo IB 3166  Madrid (MAD) 16:45  -  Londres (LHR) 18:15
        Vuelta · 15 mar 2026
        Vuelo IB 3167  Londres (LHR) 19:05  -  Madrid (MAD) 22:30
        Total: 184,20 EUR
        """
        let d = parse(plain: text)
        XCTAssertEqual(d.map(\.key), ["IB3166|2026-03-12|MAD", "IB3167|2026-03-15|LHR"])
        XCTAssertEqual(d.map(\.to), ["LHR", "MAD"])
        XCTAssertEqual(d[0].departure, utc("2026-03-12 15:45Z"))
        XCTAssertEqual(d[0].arrival, utc("2026-03-12 18:15Z"))
        XCTAssertEqual(d[0].confirmation, "K7PL2M")
        XCTAssertTrue(d.allSatisfy(\.needsReview))
    }

    func testPortugueseAndEnglishDates() {
        XCTAssertEqual(parse(plain: "O seu voo TP1364 LIS - LHR parte a 3 de abril de 2026 às 07:10 e chega às 09:55. Boa viagem com a TAP Air Portugal, até breve.").map(\.key), ["TP1364|2026-04-03|LIS"])
        XCTAssertEqual(parse(plain: "Your flight BA117 from London (LHR) to New York (JFK) departs on March 9, 2026 at 8:25 AM. Check in online 24 hours before departure.").map(\.key), ["BA117|2026-03-09|LHR"])
    }

    func testMissingYearAfterDecember() {
        let d = EmailFlightParser.parse(html: "", plain: "Tarjeta de embarque: FR 2674 OPO → MAD, 5 ene, salida 21:10, asiento 14C. Preséntate en la puerta con tiempo suficiente.",
                                        subject: "", date: utc("2026-12-28 09:00Z"))
        XCTAssertEqual(d.map(\.key), ["FR2674|2027-01-05|OPO"])
    }

    func testIgnoresUnrelatedMail() {
        for text in ["Tu pedido AB 1234 llegará el 12/03/2026. Total 45 EUR. Gracias por comprar en nuestra tienda online, esperamos verte pronto.",
                     "Oferta: vuela desde MAD a LIS por 29 EUR hasta el 30 de abril de 2026. Reserva ya tu próximo viaje con nosotros.",
                     "Factura IB 2024 con fecha 01/02/2026 del servicio de mantenimiento. IVA incluido. PDF adjunto. Un saludo cordial."] {
            XCTAssertEqual(parse(plain: text), [], text)
        }
    }

    func testMergeKeepsMostTrustedAndFillsGaps() throws {
        let n = FlightNumber("IB3166")!, day = LocalDate(iso: "2026-03-12")!
        let mailDraft = FlightDraft(number: n, from: "MAD", to: "LHR", day: day, departure: utc("2026-03-12 15:45Z"), source: .emailText)
        let pass = FlightDraft(number: n, from: "MAD", to: "LHR", day: day, seat: "4F", source: .boardingPass)
        let merged = FlightDraft.deduplicated([mailDraft, pass])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].source, .boardingPass)
        XCTAssertEqual(merged[0].seat, "4F")
        XCTAssertNotNil(merged[0].departure)
    }

    func testGmailPayload() throws {
        let body = Data("Hola ñ".utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        let json = """
        {"id":"1","internalDate":"1771581600000","payload":{"mimeType":"multipart/mixed","headers":[{"name":"SUBJECT","value":"Vuelo"}],"parts":[
        {"mimeType":"multipart/alternative","parts":[{"mimeType":"text/plain","filename":"","body":{"size":6,"data":"\(body)"}}]},
        {"mimeType":"application/octet-stream","filename":"bp.PDF","body":{"attachmentId":"a1","size":9}},
        {"mimeType":"image/gif","filename":"pixel.gif","body":{"attachmentId":"a2","size":43}}]}}
        """
        let m = try JSONDecoder().decode(GmailMessage.self, from: Data(json.utf8))
        XCTAssertEqual(m.plain, "Hola ñ"); XCTAssertEqual(m.subject, "Vuelo")
        XCTAssertEqual(m.attachments.map(\.filename), ["bp.PDF"])
        XCTAssertEqual(m.attachments.first?.kind, .pdf)
        XCTAssertEqual(m.date, utc("2026-02-20 10:00Z"))
    }

    func testPassArchive() throws {
        // ZIP creado con `zip -0`: icon.png y pass.json sin comprimir.
        let pass = Data(#"{"barcodes":[{"message":"M1TEST","format":"PKBarcodeFormatAztec"}]}"#.utf8)
        let zip = makeStoredZip([("icon.png", Data([1, 2, 3])), ("pass.json", pass)])
        XCTAssertEqual(PassArchive.barcode(in: zip) { _, _ in nil }, .init(message: "M1TEST", format: .aztec))
        XCTAssertNil(PassArchive.barcode(in: zip.prefix(60)) { _, _ in nil })
        XCTAssertNil(PassArchive.barcode(in: Data(repeating: 0, count: 500)) { _, _ in nil })
    }

    private func makeStoredZip(_ files: [(String, Data)]) -> Data {
        // Pares (valor, bytes) en little endian.
        func le(_ fields: [(Int, Int)]) -> Data {
            Data(fields.flatMap { f in (0..<f.1).map { UInt8((f.0 >> ($0 * 8)) & 0xff) } })
        }
        var out = Data(), dir = Data()
        for (name, data) in files {
            let offset = out.count, n = Data(name.utf8)
            let common: [(Int, Int)] = [(20, 2), (0, 2), (0, 2), (0, 4), (0, 4), (data.count, 4), (data.count, 4), (n.count, 2), (0, 2)]
            out.append(le([(0x04034b50, 4)] + common)); out.append(n); out.append(data)
            dir.append(le([(0x02014b50, 4), (20, 2)] + common + [(0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)])); dir.append(n)
        }
        let start = out.count
        return out + dir + le([(0x06054b50, 4), (0, 4), (files.count, 2), (files.count, 2), (dir.count, 4), (start, 4), (0, 2)])
    }
}
