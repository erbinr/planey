import XCTest
@testable import PlaneyCore

final class LogicTests: XCTestCase {
    let db = AirportDatabase.shared
    typealias Movement = FlightStatusSnapshot.Movement

    func testAirportsAndGeo() throws {
        let mad = try XCTUnwrap(db["mad"])
        XCTAssertEqual(mad.timeZone.identifier, "Europe/Madrid")
        XCTAssertEqual(db["LEMD"]?.iata, "MAD")
        XCTAssertEqual(try XCTUnwrap(db.distanceKm("MAD", "JFK")), 5770, accuracy: 25)
        XCTAssertEqual(db.search("lisb").first?.iata, "LIS")
        XCTAssertEqual(db.search("opo").first?.iata, "OPO")
        XCTAssertEqual([db["LHR"]!.displayCity, db["JFK"]!.displayCity, db["MEX"]!.displayCity, db["VLC"]!.displayCity], ["Londres", "Nueva York", "Ciudad de México", "Valencia"])
        XCTAssertTrue(db.search("londres").contains { $0.iata == "LGW" })
        XCTAssertTrue(db.search("london").contains { $0.iata == "LHR" })
        let jfk = db["JFK"]!.coordinate
        let mid = Geo.interpolate(mad.coordinate, jfk, fraction: 0.5)
        XCTAssertEqual(Geo.distanceKm(mad.coordinate, mid), Geo.distanceKm(mid, jfk), accuracy: 0.1)
        let next = Geo.project(mad.coordinate, bearing: Geo.bearing(from: mad.coordinate, to: jfk), km: 100)
        XCTAssertEqual(Geo.distanceKm(mad.coordinate, next), 100, accuracy: 0.1)
        XCTAssertEqual(Geo.distanceKm(next, jfk), Geo.distanceKm(mad.coordinate, jfk) - 100, accuracy: 0.5)
    }

    func testAeroDataBox() throws {
        let json = """
        [{"number":"IB 3166","callSign":"IBE31AB","status":"EnRoute","codeshareStatus":"IsOperator","isCargo":false,"lastUpdatedUtc":"2026-03-12 16:10Z",
        "departure":{"airport":{"iata":"MAD","name":"Madrid"},"scheduledTime":{"utc":"2026-03-12 15:45Z","local":"2026-03-12 16:45+01:00"},
        "runwayTime":{"utc":"2026-03-12 16:07Z","local":"2026-03-12 17:07+01:00"},"terminal":"4S","gate":"S24","quality":["Basic","Live"]},
        "arrival":{"airport":{"iata":"LHR","name":"London"},"scheduledTime":{"utc":"2026-03-12 18:15Z","local":"2026-03-12 18:15+00:00"},
        "revisedTime":{"utc":"2026-03-12 18:30Z","local":"2026-03-12 18:30+00:00"},"terminal":"5","baggageBelt":"7","quality":["Basic"]},
        "aircraft":{"reg":"EC-MXV","modeS":"344596","model":"Airbus A320 NEO"},
        "location":{"pressureAltitude":{"meter":10000},"altitude":{"meter":10050.0,"km":10.05},"groundSpeed":{"kt":450,"kmPerHour":833.4},
        "trueTrack":{"deg":340.0,"rad":5.9},"reportedAtUtc":"2026-03-12 16:40","lat":43.1,"lon":-3.4}}]
        """
        let s = try XCTUnwrap(AeroDataBox.pick(AeroDataBox.decode(Data(json.utf8)), from: "MAD", to: "LHR"))
        XCTAssertEqual(s.phase, .enRoute)
        XCTAssertEqual(s.departure.delayMinutes, 22); XCTAssertEqual(s.arrival.delayMinutes, 15)
        XCTAssertEqual([s.departure.gate, s.arrival.baggageBelt, s.icao24, s.registration], ["S24", "7", "344596", "EC-MXV"])
        XCTAssertEqual(s.position?.altitudeMeters, 10050)
        XCTAssertEqual(try AeroDataBox.decode(Data()), [])
        XCTAssertEqual(s, try JSONDecoder().decode(FlightStatusSnapshot.self, from: JSONEncoder().encode(s)))
    }

    func testADSB() throws {
        let now = utc("2026-03-12 16:00Z")
        let p = try XCTUnwrap(ADSB.decode(Data(#"{"ac":[{"hex":"344596","lat":43.0,"lon":-3.0,"track":0,"gs":450.0,"alt_baro":33000,"seen_pos":10}],"now":1}"#.utf8), now: now))
        XCTAssertEqual(p.reportedAt, now.addingTimeInterval(-10))
        XCTAssertGreaterThan(p.projected(to: now).latitude, 43.0)
        XCTAssertEqual(p.projected(to: now.addingTimeInterval(600)), p.coordinate, "Sin señal reciente no se inventa trayectoria")
        XCTAssertEqual(try ADSB.decode(Data(#"{"ac":[{"hex":"3","lat":1,"lon":2,"alt_baro":"ground"}]}"#.utf8))?.onGround, true)
        XCTAssertNil(try ADSB.decode(Data(#"{"ac":[]}"#.utf8)))
    }

    func assess(_ gapMinutes: Double, _ mode: LayoverMode, from: String = "OPO", at: String = "MAD", second: String? = nil, to: String = "LIS",
                bag: Bool = false, terminals: (String?, String?) = (nil, nil)) -> ConnectionAssessment {
        let t = utc("2026-03-12 12:00Z"), second = second ?? at
        return ConnectionRisk.assess(arrival: Movement(airport: at, scheduled: t, terminal: terminals.0), inboundFrom: db[from]!, at: db[at]!,
                                     departure: Movement(airport: second, scheduled: t.addingTimeInterval(gapMinutes * 60), terminal: terminals.1),
                                     from: db[second]!, onwardTo: db[to]!, mode: mode, checkedBag: bag)!
    }

    func testConnections() {
        XCTAssertEqual(assess(120, .protected).risk, .comfortable)
        XCTAssertEqual(assess(60, .protected).risk, .tight)
        XCTAssertEqual(assess(40, .protected).risk, .high)
        XCTAssertEqual(assess(10, .protected).risk, .missed)
        XCTAssertEqual(assess(75, .protected, to: "JFK", terminals: ("4", "4S")).risk, .high, "Terminal y pasaportes suman")
        XCTAssertEqual(assess(120, .protected).required, assess(120, .protected, from: "FCO").required, "Schengen no añade control")
        XCTAssertEqual(assess(120, .selfTransfer, bag: true).risk, .high)
        XCTAssertGreaterThan(assess(300, .protected, at: "LHR", second: "LGW", to: "MAD").required, 3 * 3600)
    }

    func testLeavingAirport() throws {
        let long = assess(480, .leaveAirport)
        XCTAssertEqual(try XCTUnwrap(long.outside).duration, (480 - 20 - 105) * 60)
        let short = assess(110, .leaveAirport)
        XCTAssertNil(short.outside)
        XCTAssertTrue(short.reasons.last!.contains("No queda tiempo"))
    }

    func snapshot(_ from: String, _ to: String, _ dep: String, _ arr: String, delay: Double = 0, phase: FlightPhase = .scheduled) -> FlightStatusSnapshot {
        let a = utc(dep), b = utc(arr)
        return .init(number: "X", phase: phase, departure: .init(airport: from, scheduled: a, estimated: a.addingTimeInterval(delay * 60)),
                     arrival: .init(airport: to, scheduled: b, estimated: b.addingTimeInterval(delay * 60)), aircraftModel: "Airbus A320", updated: a)
    }

    func testInbound() throws {
        let mine = snapshot("MAD", "LHR", "2026-03-12 15:45Z", "2026-03-12 18:15Z")
        let first = snapshot("OPO", "MAD", "2026-03-12 07:00Z", "2026-03-12 08:15Z")
        let last = snapshot("BCN", "MAD", "2026-03-12 13:30Z", "2026-03-12 14:50Z", delay: 60, phase: .enRoute)
        let r = try XCTUnwrap(InboundAircraft.assess(rotation: [first, last, mine], mine: mine))
        XCTAssertEqual(r.flight.departure.airport, "BCN")
        XCTAssertEqual(r.impliedDelay, 40 * 60)
        XCTAssertTrue(r.isEarlyWarning)
        XCTAssertNil(InboundAircraft.assess(rotation: [mine], mine: mine))
    }

    func testLeaveTime() {
        let p = LeaveTime.plan(scheduledDeparture: utc("2026-03-12 15:45Z"), travelTime: 40 * 60, lead: 90 * 60)
        XCTAssertEqual(p.beAtAirport, utc("2026-03-12 14:15Z"))
        XCTAssertEqual(p.leaveAt, utc("2026-03-12 13:29Z"))
    }

    func testRefreshPolicyFitsFreeQuota() {
        let dep = utc("2026-03-12 12:00Z"), arr = utc("2026-03-12 15:00Z")
        var now = dep.addingTimeInterval(-48 * 3600), calls = 0
        while true {
            calls += 1
            let phase: FlightPhase = now >= arr ? .landed : now >= dep ? .enRoute : .scheduled
            guard let i = RefreshPolicy.interval(now: now, departure: dep, arrival: arr, phase: phase, hasBelt: false) else { break }
            now += i
        }
        XCTAssertLessThanOrEqual(calls, 35)
    }

    func testWeather() throws {
        let t0 = utc("2026-03-12 12:00Z").timeIntervalSince1970
        let json = """
        {"hourly":{"time":[\(t0),\(t0 + 3600),\(t0 + 7200)],"temperature_2m":[10,11,null],"precipitation_probability":[0,80,80],
        "precipitation":[0,8,1],"weather_code":[3,95,3],"wind_speed_10m":[10,30,20],"wind_gusts_10m":[20,82.4,30],"visibility":[24000,600,9000]}}
        """
        let points = try OpenMeteo.decode(Data(json.utf8))
        XCTAssertEqual(points.count, 2, "Las horas sin datos se descartan")
        let e = WeatherAnalysis.events(points, around: utc("2026-03-12 13:00Z"), zone: .gmt)
        XCTAssertEqual(Set(e.map(\.title)), ["Tormenta", "Viento fuerte", "Niebla", "Lluvia intensa"])
        XCTAssertEqual(e.last?.severity, .notice)
        XCTAssertTrue(e.first { $0.title == "Viento fuerte" }!.detail.contains("82 km/h"))
        XCTAssertNil(WeatherAnalysis.nearest(points, to: utc("2026-03-14 13:00Z")))
        XCTAssertTrue(OpenMeteo.url(db["MAD"]!.coordinate, around: utc("2026-03-12 22:00Z")).absoluteString.contains("end_date=2026-03-13"))
    }

    func testAerodromeHazards() {
        XCTAssertEqual(AerodromeReport.hazards("LEMD 121200Z 24025G45KT 0800 +TSRA FG BKN020CB 12/10 Q1002"),
                       ["rachas de 83 km/h", "tormenta", "lluvia fuerte", "niebla", "cumulonimbos"])
        XCTAssertEqual(AerodromeReport.hazards("LPPT 121200Z 36008KT CAVOK 18/08 Q1022 NOSIG"), [])
    }

    func testPassport() {
        func f(_ n: String, _ a: String, _ b: String, _ d: String, _ dep: String? = nil, _ arr: String? = nil) -> FlownFlight {
            .init(number: FlightNumber(n)!, from: a, to: b, day: LocalDate(iso: d)!, departure: dep.map(utc), arrival: arr.map(utc))
        }
        let all = [f("IB3166", "MAD", "LHR", "2026-03-12", "2026-03-12 15:45Z", "2026-03-12 18:15Z"), f("IB3167", "LHR", "MAD", "2026-03-15"),
                   f("TP1364", "LIS", "LHR", "2026-05-01"), f("FR1", "MAD", "OPO", "2025-01-01")]
        let s = PassportSummary.make(all, year: 2026, home: "MAD")
        XCTAssertEqual(s.flights, 3)
        XCTAssertEqual(s.topDestinations, [.init(code: "LHR", count: 2)], "Volver a casa no es un destino")
        XCTAssertEqual(s.countries, ["ES", "GB", "PT"])
        XCTAssertEqual(s.km, 1245 * 2 + 1564, accuracy: 30)
        XCTAssertEqual(s.estimatedDurations, 2)
        XCTAssertEqual(s.byMonth[2], 2)
        XCTAssertEqual(PassportSummary.make(all, year: nil, home: nil).flights, 4)
        XCTAssertEqual(PassportSummary.make([], year: nil, home: nil).flights, 0)
    }

    func testNameMatch() {
        XCTAssertTrue(NameMatch.plausible("GARCIALOPEZ/ANAMARIA MRS", profile: "Ana García"))
        XCTAssertTrue(NameMatch.plausible("", profile: "Ana"))
        XCTAssertFalse(NameMatch.plausible("Luc Desmarais", profile: "Ana García"))
    }

    func testSky() {
        let mad = db["MAD"]!.coordinate, jfk = db["JFK"]!.coordinate
        // Mediodía solar en Madrid: 90 - latitud ± inclinación.
        XCTAssertEqual(Sky.sunAltitude(at: mad, utc("2026-06-21 12:16Z")), 72.9, accuracy: 0.7)
        XCTAssertEqual(Sky.sunAltitude(at: mad, utc("2026-12-21 12:12Z")), 26.1, accuracy: 0.7)
        XCTAssertLessThan(Sky.sunAltitude(at: mad, utc("2026-12-21 23:30Z")), -60)
        XCTAssertEqual(Sky.sunAltitude(at: mad, utc("2026-03-20 18:23Z")), 0, accuracy: 1.5)
        let night = Sky.along(from: jfk, to: mad, departure: utc("2026-12-21 23:30Z"), arrival: utc("2026-12-22 08:30Z"))
        XCTAssertEqual(Sky.describe(night), "Sales de noche y llegas de día")
    }
}
