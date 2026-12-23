import Foundation

/// Respuesta de AeroDataBox `/flights/{searchBy}/{param}/{date}`.
public enum AeroDataBox {
    struct Time: Decodable { let utc: String }
    struct AirportRef: Decodable { let iata: String?, icao: String?, name: String? }
    struct Movement: Decodable {
        let airport: AirportRef
        let scheduledTime: Time?, revisedTime: Time?, predictedTime: Time?, runwayTime: Time?
        let terminal: String?, gate: String?, checkInDesk: String?, baggageBelt: String?
    }
    struct Aircraft: Decodable { let reg: String?, modeS: String?, model: String? }
    struct Meters: Decodable { let meter: Double? }
    struct Speed: Decodable { let kmPerHour: Double? }
    struct Track: Decodable { let deg: Double? }
    struct Location: Decodable {
        let lat: Double, lon: Double
        let altitude: Meters?, groundSpeed: Speed?, trueTrack: Track?
        let reportedAtUtc: String
    }
    struct Flight: Decodable {
        let number: String?, callSign: String?, status: String?
        let departure: Movement, arrival: Movement
        let aircraft: Aircraft?, location: Location?
        let lastUpdatedUtc: String?
    }

    public static func decode(_ data: Data, now: Date = .now) throws -> [FlightStatusSnapshot] {
        if data.isEmpty { return [] } // 204: vuelo desconocido en esa fecha
        return try JSONDecoder().decode([Flight].self, from: data).map { snapshot($0, now: now) }
    }

    /// Un número de vuelo puede tener varias etapas el mismo día: elige la de la ruta guardada.
    public static func pick(_ list: [FlightStatusSnapshot], from: String, to: String) -> FlightStatusSnapshot? {
        list.first { $0.departure.airport == from && $0.arrival.airport == to } ?? list.first { $0.departure.airport == from }
    }

    static func snapshot(_ f: Flight, now: Date) -> FlightStatusSnapshot {
        let dep = movement(f.departure), arr = movement(f.arrival)
        let position = f.location.flatMap { l in
            date(l.reportedAtUtc).map {
                AircraftPosition(coordinate: Coordinate(latitude: l.lat, longitude: l.lon), track: l.trueTrack?.deg,
                                 groundSpeedKmh: l.groundSpeed?.kmPerHour, altitudeMeters: l.altitude?.meter, reportedAt: $0)
            }
        }
        return FlightStatusSnapshot(number: f.number ?? "", phase: phase(f, dep: dep, arr: arr, now: now), departure: dep, arrival: arr,
                                    aircraftModel: f.aircraft?.model, registration: f.aircraft?.reg, icao24: f.aircraft?.modeS?.lowercased(),
                                    callSign: f.callSign, position: position, updated: f.lastUpdatedUtc.flatMap(date) ?? now)
    }

    private static func phase(_ f: Flight, dep: FlightStatusSnapshot.Movement, arr: FlightStatusSnapshot.Movement, now: Date) -> FlightPhase {
        switch f.status {
        case "Canceled", "CanceledUncertain": return .cancelled
        case "Diverted": return .diverted
        case "Arrived": return .landed
        case "Departed", "EnRoute", "Approaching": return .enRoute
        case "CheckIn": return .checkIn
        case "Boarding": return .boarding
        case "GateClosed": return .gateClosed
        default:
            // "Expected", "Delayed" y "Unknown" no dicen si ya despegó; la hora real de pista sí.
            if f.arrival.runwayTime.flatMap({ date($0.utc) }).map({ $0 <= now }) == true { return .landed }
            if f.departure.runwayTime.flatMap({ date($0.utc) }).map({ $0 <= now }) == true { return .enRoute }
            return .scheduled
        }
    }

    private static func movement(_ m: Movement) -> FlightStatusSnapshot.Movement {
        .init(airport: m.airport.iata ?? m.airport.icao ?? "", scheduled: m.scheduledTime.flatMap { date($0.utc) },
              estimated: [m.runwayTime, m.revisedTime, m.predictedTime].compactMap { $0 }.first.flatMap { date($0.utc) },
              terminal: m.terminal?.nonEmpty, gate: m.gate?.nonEmpty, checkInDesk: m.checkInDesk?.nonEmpty, baggageBelt: m.baggageBelt?.nonEmpty)
    }

    static func date(_ s: String) -> Date? { FlexibleDate.parse(s, zone: .gmt)?.instant }
}

/// Formato "v2" que comparten airplanes.live y adsb.lol.
public enum ADSB {
    struct Response: Decodable { let ac: [Item]?, now: Double? }
    struct Item: Decodable {
        let hex: String?, lat: Double?, lon: Double?, track: Double?, gs: Double?, seen_pos: Double?
        let ground: Bool
        let altitudeFeet: Double?

        enum Keys: String, CodingKey { case hex, lat, lon, track, gs, seen_pos, alt_baro }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            hex = try? c.decode(String.self, forKey: .hex)
            lat = try? c.decode(Double.self, forKey: .lat)
            lon = try? c.decode(Double.self, forKey: .lon)
            track = try? c.decode(Double.self, forKey: .track)
            gs = try? c.decode(Double.self, forKey: .gs)
            seen_pos = try? c.decode(Double.self, forKey: .seen_pos)
            // alt_baro es un número en pies o la cadena "ground".
            ground = (try? c.decode(String.self, forKey: .alt_baro)) == "ground"
            altitudeFeet = try? c.decode(Double.self, forKey: .alt_baro)
        }
    }

    public static func decode(_ data: Data, now: Date = .now) throws -> AircraftPosition? {
        let r = try JSONDecoder().decode(Response.self, from: data)
        guard let a = r.ac?.first(where: { $0.lat != nil && $0.lon != nil }) else { return nil }
        return AircraftPosition(coordinate: Coordinate(latitude: a.lat!, longitude: a.lon!), track: a.track,
                                groundSpeedKmh: a.gs.map { $0 * 1.852 }, altitudeMeters: a.altitudeFeet.map { $0 * 0.3048 },
                                onGround: a.ground, reportedAt: now.addingTimeInterval(-(a.seen_pos ?? 0)))
    }
}
