import Foundation
import Security

/// Claves y tokens: solo en el llavero de este dispositivo, nunca en iCloud ni en la base de datos.
enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "planey", kSecAttrAccount as String: key]
    }
    static func get(_ key: String) -> String? {
        var q = query(key), out: CFTypeRef?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func set(_ value: String?, for key: String) {
        SecItemDelete(query(key) as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        // Accesible tras el primer desbloqueo para que funcione la actualización en segundo plano.
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}

enum FlightDataProvider: String, CaseIterable, Identifiable {
    case worker, rapidAPI, apiMarket
    var id: String { rawValue }
    var label: String {
        switch self {
        case .worker: "Mi Worker (con avisos push)"
        case .rapidAPI: "AeroDataBox por RapidAPI"
        case .apiMarket: "AeroDataBox por API.Market"
        }
    }
}

enum AppSettings {
    static var provider: FlightDataProvider {
        get { UserDefaults.standard.string(forKey: "provider").flatMap(FlightDataProvider.init) ?? .rapidAPI }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "provider") }
    }
    static var workerURL: URL? {
        // Solo HTTPS: el secreto viaja en la cabecera.
        UserDefaults.standard.string(forKey: "workerURL").flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
    }
    static var workerSecret: String? { Keychain.get("workerSecret") }
    static var flightKey: String? { Keychain.get("flightKey") }
    static var googleClientID: String? {
        (Bundle.main.object(forInfoDictionaryKey: "PlaneyGoogleClientID") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: "deviceID") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "deviceID")
        return id
    }
    static var isConfigured: Bool { provider == .worker ? workerURL != nil && workerSecret != nil : flightKey != nil }
}

struct ServiceError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum HTTP {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static func data(_ request: URLRequest, service: String) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401, 403: throw ServiceError("\(service) rechaza la clave. Revísala en Perfil.")
        case 429: throw ServiceError("Has agotado la cuota de \(service) por ahora.")
        case let code: throw ServiceError("\(service) no responde bien (error \(code)).")
        }
    }
}
