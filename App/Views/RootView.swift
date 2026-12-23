import PlaneyCore
import SwiftData
import SwiftUI

struct RootView: View {
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @AppStorage(ActiveProfile.key) private var activeID = ""
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var openedFlight: Flight?
    @State private var message: String?
    @State private var tab = UserDefaults.standard.string(forKey: "tab") ?? "flights"

    private var profile: UserProfile? { profiles.first { $0.id.uuidString == activeID } ?? profiles.first }

    var body: some View {
        Group {
            if let profile {
                TabView(selection: $tab) {
                    Tab("Vuelos", systemImage: "airplane.departure", value: "flights") { FlightsView(profile: profile, opened: $openedFlight) }
                    Tab("En vivo", systemImage: "map", value: "map") { LiveMapView(profile: profile) }
                    Tab("Pasaporte", systemImage: "book.closed", value: "passport") { PassportView(profile: profile) }
                    Tab("Perfil", systemImage: "person.crop.circle", value: "profile") { ProfileView(profile: profile) }
                }
                .id(profile.id)
                .task(id: "\(profile.id)\(phase == .active)") { if phase == .active { await opened(profile) } }
            } else {
                ProfileSetupView()
            }
        }
        .tint(Theme.petrol).foregroundStyle(Theme.ink)
        .onOpenURL { open($0) }
        .alert("Planey", isPresented: .init(get: { message != nil }, set: { if !$0 { message = nil } })) {} message: { Text(message ?? "") }
    }

    /// Al abrir la app: lo que el usuario necesita antes (hora de salir y estado) va primero, y el correo después.
    private func opened(_ profile: UserProfile) async {
        #if DEBUG
        if Demo.isOn { openedFlight = Demo.flightToOpen(profile); return }
        #endif
        await Refresher.shared.refresh(profile, context: context)
        let next = profile.allFlights.filter { !$0.needsReview && !$0.isPast && $0.bestDeparture > .now }.min { $0.bestDeparture < $1.bestDeparture }
        if let next { await LeavePlanner.shared.update(next, profile: profile) }
        await GmailSync.shared.sync(profile, context: context)
    }

    private func open(_ url: URL) {
        guard let profile else { return }
        if url.scheme == "planey" {
            openedFlight = profile.allFlights.first { $0.id.uuidString == url.lastPathComponent }
            return
        }
        let result = PassFile.importFile(url, into: profile, context: context)
        if let first = result.first { openedFlight = first } else { message = "No he encontrado una tarjeta de embarque en ese archivo." }
    }
}

@MainActor
enum PassFile {
    static func importFile(_ url: URL, into profile: UserProfile, context: ModelContext) -> [Flight] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return [] }
        return importData(data, name: url.lastPathComponent, kind: PassImporter.kind(of: url), into: profile, context: context)
    }

    static func importData(_ data: Data, name: String, kind: GmailMessage.Attachment.Kind, into profile: UserProfile, context: ModelContext) -> [Flight] {
        store(PassImporter.scan(data, name: name, kind: kind, reference: .now), into: profile, context: context)
    }

    static func store(_ passes: [ScannedPass], into profile: UserProfile, context: ModelContext) -> [Flight] {
        let flights = passes.flatMap { FlightStore.attach($0, to: profile, context: context) }
        // Lo ha cargado el usuario a mano: no hace falta que lo confirme.
        flights.forEach { $0.needsReview = false; $0.dismissed = false }
        try? context.save()
        return flights
    }
}

// MARK: Piezas comunes

struct Card<Content: View>: View {
    var title: String?
    var symbol: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Label(title, systemImage: symbol ?? "circle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.petrol)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 18))
    }
}

/// Hilo punteado entre origen y destino con el avión en su punto del recorrido.
struct RouteThread: View {
    var progress: Double
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, t = min(1, max(0, progress))
            let c = CGPoint(x: w / 2, y: -h * 0.6)
            let start = CGPoint(x: 4, y: h - 4), end = CGPoint(x: w - 4, y: h - 4)
            let path = Path { $0.move(to: start); $0.addQuadCurve(to: end, control: c) }
            let p = Self.bezier(start, c, end, t)
            let ahead = Self.bezier(start, c, end, min(1, t + 0.01)), behind = Self.bezier(start, c, end, max(0, t - 0.01))
            let slope: Double = atan2(ahead.y - behind.y, ahead.x - behind.x)
            path.stroke(Theme.petrol.opacity(0.35), style: .init(lineWidth: 2, lineCap: .round, dash: [1, 6]))
            path.trimmedPath(from: 0, to: t).stroke(Theme.apricot, style: .init(lineWidth: 2.5, lineCap: .round))
            Image(systemName: "airplane").font(.footnote).foregroundStyle(Theme.apricot).rotationEffect(.radians(slope)).position(p)
        }
        .frame(height: 34).accessibilityHidden(true)
    }

    private static func bezier(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        let wa: Double = u * u, wc: Double = 2 * u * t, wb: Double = t * t
        return CGPoint(x: wa * a.x + wc * c.x + wb * b.x, y: wa * a.y + wc * c.y + wb * b.y)
    }
}

extension FlightPhase {
    var label: String {
        switch self {
        case .scheduled: "Programado"
        case .checkIn: "Facturación abierta"
        case .boarding: "Embarcando"
        case .gateClosed: "Puerta cerrada"
        case .enRoute: "En vuelo"
        case .landed: "Ha llegado"
        case .cancelled: "Cancelado"
        case .diverted: "Desviado"
        }
    }
}

extension Flight {
    var statusLine: (text: String, color: Color) {
        let s = status
        if isCancelled { return ("Cancelado", Theme.bad) }
        if s.phase == .diverted { return ("Desviado", Theme.bad) }
        let delay = s.phase.isAirborne || s.phase == .landed ? s.arrival.delayMinutes : s.departure.delayMinutes
        if snapshot == nil { return (timeKnown ? "Según la reserva" : "Hora por confirmar", .secondary) }
        if delay >= 10 { return ("\(s.phase.label) · +\(delay) min", Theme.apricot) }
        return ("\(s.phase.label) · a su hora", Theme.good)
    }
}

func durationText(_ t: TimeInterval) -> String {
    let m = Int((abs(t) / 60).rounded())
    return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
}
