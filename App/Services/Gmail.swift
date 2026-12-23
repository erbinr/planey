import AuthenticationServices
import CryptoKit
import Foundation
import PlaneyCore
import SwiftData
import UIKit

/// OAuth de Google con PKCE. El iPhone habla directamente con Gmail, con permiso solo de lectura.
@MainActor
final class GmailAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GmailAuth()
    private var access: [UUID: (token: String, expires: Date)] = [:]
    private var session: ASWebAuthenticationSession?

    private struct TokenResponse: Decodable { let access_token: String, expires_in: Double, refresh_token: String? }
    private struct GoogleProfile: Decodable { let emailAddress: String }

    func connect(_ profile: UserProfile) async throws {
        guard let client = AppSettings.googleClientID else { throw ServiceError("Falta GOOGLE_CLIENT_ID en Config/Local.xcconfig.") }
        let scheme = client.split(separator: ".").reversed().joined(separator: ".")
        let redirect = "\(scheme):/oauth2redirect"
        let verifier = Self.random(), state = Self.random()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: client), .init(name: "redirect_uri", value: redirect), .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "https://www.googleapis.com/auth/gmail.readonly"), .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: scheme) { url, error in
                if let url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? ServiceError("Conexión cancelada.")) }
            }
            s.presentationContextProvider = self
            session = s
            s.start()
        }
        session = nil
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state, let code = items.first(where: { $0.name == "code" })?.value else {
            throw ServiceError("Google no ha autorizado el acceso.")
        }
        let t = try await token(["client_id": client, "code": code, "code_verifier": verifier, "redirect_uri": redirect, "grant_type": "authorization_code"])
        guard let refresh = t.refresh_token else { throw ServiceError("Google no ha devuelto un acceso permanente. Vuelve a intentarlo.") }
        Keychain.set(refresh, for: key(profile))
        access[profile.id] = (t.access_token, .now.addingTimeInterval(t.expires_in - 60))
        let me = try JSONDecoder().decode(GoogleProfile.self, from: try await get("profile", [], profile))
        if profile.gmailAddress != me.emailAddress { profile.gmailLastSync = nil }
        profile.gmailAddress = me.emailAddress
    }

    func isConnected(_ profile: UserProfile) -> Bool { Keychain.get(key(profile)) != nil }

    func disconnect(_ profile: UserProfile) async {
        if let refresh = Keychain.get(key(profile)) {
            var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            r.httpMethod = "POST"
            r.httpBody = Self.form(["token": refresh])
            _ = try? await HTTP.session.data(for: r)
        }
        Keychain.set(nil, for: key(profile))
        access[profile.id] = nil
        profile.gmailAddress = nil
    }

    func get(_ path: String, _ query: [URLQueryItem], _ profile: UserProfile) async throws -> Data {
        var c = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/\(path)")!
        if !query.isEmpty { c.queryItems = query }
        var r = URLRequest(url: c.url!)
        r.setValue("Bearer \(try await validToken(profile))", forHTTPHeaderField: "Authorization")
        for attempt in 0..<4 {
            let (data, response) = try await HTTP.session.data(for: r)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) { return data }
            // Gmail limita por minuto: al leer años de correo es normal tener que esperar.
            let limited = code == 429 || code >= 500 || (code == 403 && String(decoding: data, as: UTF8.self).contains("ateLimitExceeded"))
            guard limited, attempt < 3 else { throw ServiceError("Gmail ha devuelto el error \(code).") }
            try await Task.sleep(for: .seconds(pow(2, Double(attempt + 1))))
        }
        throw ServiceError("Gmail no responde.")
    }

    private func validToken(_ profile: UserProfile) async throws -> String {
        if let a = access[profile.id], a.expires > .now { return a.token }
        guard let refresh = Keychain.get(key(profile)), let client = AppSettings.googleClientID else { throw ServiceError("Conecta Gmail en Perfil.") }
        let t = try await token(["client_id": client, "refresh_token": refresh, "grant_type": "refresh_token"])
        access[profile.id] = (t.access_token, .now.addingTimeInterval(t.expires_in - 60))
        return t.access_token
    }

    private func token(_ fields: [String: String]) async throws -> TokenResponse {
        var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        r.httpMethod = "POST"
        r.httpBody = Self.form(fields)
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await HTTP.session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ServiceError(String(decoding: data, as: UTF8.self).contains("invalid_grant")
                ? "El acceso a Gmail ha caducado. Vuelve a conectarlo en Perfil." : "Google no ha aceptado la conexión.")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func key(_ p: UserProfile) -> String { "gmail.\(p.id.uuidString)" }
    private static func form(_ f: [String: String]) -> Data {
        let ok = CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))
        return Data(f.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: ok)!)" }.joined(separator: "&").utf8)
    }
    private static func random() -> String { base64URL(Data(SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) })) }
    private static func base64URL(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}

@MainActor
@Observable
final class GmailSync {
    static let shared = GmailSync()
    private(set) var isRunning = false
    private(set) var read = 0
    private(set) var found = 0
    var error: String?

    private struct Page: Decodable { struct Ref: Decodable { let id: String }; let messages: [Ref]?, nextPageToken: String? }
    private struct AttachmentBody: Decodable { let data: String }
    private struct Extracted { var drafts: [FlightDraft] = []; var passes: [ScannedPass] = [] }

    /// La primera vez recorre todo el histórico; después, solo lo nuevo. Si se interrumpe, retoma donde estaba.
    func sync(_ profile: UserProfile, context: ModelContext) async {
        guard !isRunning, GmailAuth.shared.isConnected(profile) else { return }
        isRunning = true; read = 0; found = 0; error = nil
        defer { isRunning = false }
        let started = Date.now
        var done = Set((profile.mails ?? []).map(\.messageID))
        do {
            var page: String?
            repeat {
                var q: [URLQueryItem] = [.init(name: "q", value: GmailQuery.flights(after: profile.gmailLastSync)), .init(name: "maxResults", value: "100")]
                if let page { q.append(.init(name: "pageToken", value: page)) }
                let list = try JSONDecoder().decode(Page.self, from: try await GmailAuth.shared.get("messages", q, profile))
                let pending = (list.messages ?? []).map(\.id).filter { !done.contains($0) }
                for start in stride(from: 0, to: pending.count, by: 6) {
                    try Task.checkCancellation()
                    let batch = Array(pending[start..<min(start + 6, pending.count)])
                    let results = try await withThrowingTaskGroup(of: (String, Extracted).self) { group in
                        for id in batch { group.addTask { (id, try await self.extract(id, profile)) } }
                        return try await group.reduce(into: []) { $0.append($1) }
                    }
                    for (id, e) in results {
                        found += FlightStore.upsert(e.drafts, into: profile, context: context).count
                        for p in e.passes { _ = FlightStore.attach(p, to: profile, context: context) }
                        context.insert(ProcessedMail(messageID: id, profile: profile))
                        done.insert(id)
                        read += 1
                    }
                    try context.save()
                }
                page = list.nextPageToken
            } while page != nil
            profile.gmailLastSync = started
            try context.save()
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func extract(_ id: String, _ profile: UserProfile) async throws -> Extracted {
        let m = try JSONDecoder().decode(GmailMessage.self, from: try await GmailAuth.shared.get("messages/\(id)", [.init(name: "format", value: "full")], profile))
        var files: [(GmailMessage.Attachment, Data)] = []
        for a in m.attachments.prefix(8) {
            if let d = a.inlineData { files.append((a, d)) } else if let aid = a.id {
                let body = try JSONDecoder().decode(AttachmentBody.self, from: try await GmailAuth.shared.get("messages/\(id)/attachments/\(aid)", [], profile))
                if let d = GmailMessage.decodeBase64URL(body.data) { files.append((a, d)) }
            }
        }
        // Análisis de texto, PDF e imágenes fuera del hilo principal.
        return await Task.detached(priority: .utility) { [files] in
            var e = Extracted()
            e.drafts = EmailFlightParser.parse(html: m.html, plain: m.plain, subject: m.subject, date: m.date)
            for (a, d) in files {
                let passes = PassImporter.scan(d, name: a.filename, kind: a.kind, reference: m.date)
                e.passes += passes
                if passes.isEmpty, e.drafts.isEmpty, a.kind == .pdf {
                    e.drafts += TextFlightParser.parse(PassImporter.pdfText(d), reference: m.date)
                }
            }
            return e
        }.value
    }
}
