import Foundation

// MARK: Conexiones

/// Qué piensa hacer el viajero entre dos vuelos enlazados.
public enum LayoverMode: String, Codable, CaseIterable, Sendable {
    /// Misma reserva: sin salir de la zona de embarque y con la maleta facturada hasta el final.
    case protected
    /// Billetes separados: recoger maleta, facturar y pasar el control otra vez.
    case selfTransfer
    /// Escala en la que se sale del aeropuerto.
    case leaveAirport
}

public struct ConnectionAssessment: Hashable, Sendable {
    public enum Risk: Int, Sendable, Comparable {
        case comfortable, tight, high, missed
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public let layover: TimeInterval
    public let required: TimeInterval
    public let risk: Risk
    public let reasons: [String]
    /// Solo en `.leaveAirport`: cuándo se estaría fuera y a qué hora volver.
    public let outside: DateInterval?
    public var slack: TimeInterval { layover - required }
}

public enum ConnectionRisk {
    /// Tiempos orientativos, no el mínimo oficial (MCT) del aeropuerto; `extraMargin` permite ajustarlos.
    public static func assess(arrival: FlightStatusSnapshot.Movement, inboundFrom: Airport, at first: Airport,
                              departure: FlightStatusSnapshot.Movement, from second: Airport, onwardTo: Airport,
                              mode: LayoverMode, checkedBag: Bool, extraMargin: TimeInterval = 0) -> ConnectionAssessment? {
        guard let landed = arrival.best, let leaves = departure.best else { return nil }
        let layover = leaves.timeIntervalSince(landed)
        let borderIn = Borders.crossed(from: inboundFrom.countryCode, to: first.countryCode)
        let borderOut = Borders.crossed(from: second.countryCode, to: onwardTo.countryCode)
        var minutes = 0.0
        var reasons: [String] = []
        func need(_ m: Double, _ why: String) { minutes += m; reasons.append(why) }

        // La puerta cierra antes de la hora de salida: ese tiempo no existe para conectar.
        need(20, "Cierre de puerta 20 min antes")
        if mode == .protected, first.iata == second.iata {
            need(25, "Desembarque y traslado a la puerta")
            if let a = arrival.terminal, let b = departure.terminal, a != b { need(20, "Cambio de terminal \(a) → \(b)") }
            if borderIn || borderOut { need(25, "Control de pasaportes") }
        } else {
            need(20, "Desembarque y salida")
            if borderIn { need(30, "Control de pasaportes a la llegada") }
            if checkedBag { need(30, "Recogida de maleta"); need(40, "Facturación: el mostrador cierra antes") }
            need(30, "Control de seguridad")
            if borderOut { need(15, "Control de pasaportes a la salida") }
        }
        if first.iata != second.iata {
            let km = Geo.distanceKm(first.coordinate, second.coordinate)
            need(45 + km * 1.6, "Traslado de \(first.iata) a \(second.iata) (~\(Int(km)) km)")
        }
        if extraMargin > 0 { need(extraMargin / 60, "Tu margen extra") }

        let required = minutes * 60, slack = layover - required
        let risk: ConnectionAssessment.Risk = layover < 20 * 60 ? .missed : slack < 0 ? .high : slack < 30 * 60 ? .tight : .comfortable

        var outside: DateInterval?
        if mode == .leaveAirport {
            let out = landed.addingTimeInterval((20 + (borderIn ? 30 : 0) + (checkedBag ? 30 : 0)) * 60)
            let back = leaves.addingTimeInterval(-(borderOut ? 150 : 105) * 60 - extraMargin)
            if back > out { outside = DateInterval(start: out, end: back) }
            else { reasons.append("No queda tiempo útil para salir del aeropuerto") }
        }
        return ConnectionAssessment(layover: layover, required: required, risk: risk, reasons: reasons, outside: outside)
    }

    /// ¿Puede proponerse como conexión? Mismo aeropuerto (u otro a menos de 100 km) y menos de 24 h.
    public static func isPlausible(arrival: Date, at a: Airport, departure: Date, from b: Airport) -> Bool {
        let gap = departure.timeIntervalSince(arrival)
        return gap > -3 * 3600 && gap < 24 * 3600 && (a.iata == b.iata || Geo.distanceKm(a.coordinate, b.coordinate) < 100)
    }
}

// MARK: Avión entrante

public struct InboundAssessment: Hashable, Sendable {
    public let flight: FlightStatusSnapshot
    public let turnaround: TimeInterval
    /// Retraso que el avión entrante impone a tu salida, aunque la aerolínea aún no lo haya anunciado.
    public let impliedDelay: TimeInterval
    /// `true` si es más de 10 min peor de lo que dice ahora la aerolínea.
    public let isEarlyWarning: Bool
}

public enum InboundAircraft {
    /// `rotation`: todos los vuelos de esa matrícula en el día.
    public static func assess(rotation: [FlightStatusSnapshot], mine: FlightStatusSnapshot) -> InboundAssessment? {
        guard let scheduled = mine.departure.scheduled, let current = mine.departure.best else { return nil }
        let candidate = rotation
            .filter { $0.arrival.airport == mine.departure.airport && $0.phase != .cancelled }
            .filter { f in
                guard let d = f.departure.scheduled else { return false }
                return d < scheduled && (f.arrival.scheduled ?? d) <= scheduled.addingTimeInterval(1800)
            }
            .max { ($0.departure.scheduled ?? .distantPast) < ($1.departure.scheduled ?? .distantPast) }
        guard let inbound = candidate, let lands = inbound.arrival.best else { return nil }
        let turnaround = minimumTurnaround(model: mine.aircraftModel ?? inbound.aircraftModel)
        let earliest = lands.addingTimeInterval(turnaround)
        return InboundAssessment(flight: inbound, turnaround: turnaround, impliedDelay: max(0, earliest.timeIntervalSince(scheduled)),
                                 isEarlyWarning: earliest.timeIntervalSince(current) > 600)
    }

    static func minimumTurnaround(model: String?) -> TimeInterval {
        let m = (model ?? "").uppercased()
        let wide = ["A330", "A340", "A350", "A380", "747", "767", "777", "787"].contains { m.contains($0) }
        let regional = ["ATR", "CRJ", "DASH", "DHC", "EMBRAER 1", "ERJ"].contains { m.contains($0) }
        return (wide ? 75 : regional ? 25 : 35) * 60
    }
}

// MARK: Hora de salir

public struct LeavePlan: Hashable, Sendable {
    public let leaveAt: Date
    public let beAtAirport: Date
    public let travelTime: TimeInterval
}

public enum LeaveTime {
    /// Se calcula con la hora programada, no con la retrasada: los retrasos se recuperan y el mostrador cierra a su hora.
    public static func plan(scheduledDeparture: Date, travelTime: TimeInterval, lead: TimeInterval) -> LeavePlan {
        let arrive = scheduledDeparture.addingTimeInterval(-lead)
        let buffer = max(5 * 60, travelTime * 0.15)
        return LeavePlan(leaveAt: arrive.addingTimeInterval(-travelTime - buffer), beAtAirport: arrive, travelTime: travelTime)
    }
}

// MARK: Frecuencia de consulta

public enum RefreshPolicy {
    /// Espera mínima entre consultas de pago. Concentra la cuota gratuita en las horas que importan; `nil` = no consultar más.
    public static func interval(now: Date, departure: Date, arrival: Date, phase: FlightPhase, hasBelt: Bool) -> TimeInterval? {
        if phase == .cancelled { return nil }
        if phase == .landed { return hasBelt || now > arrival.addingTimeInterval(3600) ? nil : 15 * 60 }
        if now > arrival.addingTimeInterval(12 * 3600) { return nil }
        let toDeparture = departure.timeIntervalSince(now)
        if toDeparture > 48 * 3600 { return 24 * 3600 }
        if toDeparture > 24 * 3600 { return 12 * 3600 }
        if toDeparture > 6 * 3600 { return 4 * 3600 }
        if toDeparture > 3 * 3600 { return 3600 }
        if phase.isAirborne { return arrival.timeIntervalSince(now) > 3600 ? 3600 : 20 * 60 }
        return 20 * 60
    }
}
