import Foundation

/// Cliente del Worker que vigila los vuelos con la app cerrada. Solo recibe vuelo, fecha y ruta: ni nombre, ni reserva, ni correo.
actor PushBackend {
    static let shared = PushBackend()

    private func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async {
        guard AppSettings.provider == .worker, let base = AppSettings.workerURL, let secret = AppSettings.workerSecret else { return }
        var r = URLRequest(url: base.appending(path: path))
        r.httpMethod = method
        r.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        _ = try? await HTTP.data(r, service: "Worker")
    }

    func register(apnsToken: String? = nil, startToken: String? = nil) async {
        var body: [String: Any] = [:]
        body["apnsToken"] = apnsToken
        body["startToken"] = startToken
        #if DEBUG
        body["sandbox"] = true
        #else
        body["sandbox"] = false
        #endif
        await send("PUT", "v1/devices/\(AppSettings.deviceID)", body)
    }

    struct Tracked: Sendable {
        let id: UUID, number: String, day: String, from: String, to: String, toCity: String, fromZone: String, toZone: String
        let departure: Double, arrival: Double
    }

    func track(_ f: Tracked) async {
        await send("PUT", "v1/flights/\(f.id.uuidString)", [
            "deviceId": AppSettings.deviceID, "number": f.number, "date": f.day, "from": f.from, "to": f.to, "toCity": f.toCity,
            "fromZone": f.fromZone, "toZone": f.toZone, "departure": f.departure, "arrival": f.arrival,
        ])
    }
    func untrack(_ id: UUID) async { await send("DELETE", "v1/flights/\(id.uuidString)") }
    func activity(_ flightID: String, token: String) async { await send("PUT", "v1/flights/\(flightID)/activity", ["token": token]) }
}
