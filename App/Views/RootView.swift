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
        .tint(Theme.action).foregroundStyle(Theme.ink)
        .onOpenURL { open($0) }
        .alert("Planey", isPresented: .init(get: { message != nil }, set: { if !$0 { message = nil } })) {} message: { Text(message ?? "") }
    }

    /// Al abrir la app: lo que el usuario necesita antes (hora de salir y estado) va primero, y el correo después.
    private func opened(_ profile: UserProfile) async {
        #if DEBUG
        if Demo.isOn {
            openedFlight = Demo.flightToOpen(profile)
            await LiveActivities.sync(profile.allFlights.filter { !$0.isPast && !$0.needsReview })
            return
        }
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

/// Bloque de contenido: título, texto y una línea que lo separa del siguiente. Sin tarjetas.
struct Block<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader) }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 22)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 20) }
    }
}

/// Dato con su nombre debajo, la pareja que más se repite en la app.
struct Fact: View {
    let label: String, value: String?
    var size: CGFloat = 22
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "–").font(.cockpit(size)).foregroundStyle(value == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.ink))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

struct ActionLabel: View {
    let title: String, symbol: String
    var body: some View {
        Label(title, systemImage: symbol).font(.headline).foregroundStyle(Theme.mist)
            .frame(maxWidth: .infinity, minHeight: 52).background(Theme.action, in: .rect(cornerRadius: 10))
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
    var sky: SkyStrip { SkyStrip(from: from, to: to, departure: status.departure.best, arrival: status.arrival.best) }
    func sky(progressAt now: Date) -> SkyStrip {
        SkyStrip(from: from, to: to, departure: status.departure.best, arrival: status.arrival.best, progress: status.progress(at: now))
    }
    /// Puerta antes de volar y cinta al llegar.
    var sign: Sign? {
        let s = status
        if s.phase.isAirborne || s.phase == .landed { return s.arrival.baggageBelt.map { Sign(label: "Cinta", value: $0) } }
        return s.departure.gate.map { Sign(label: "Puerta", value: $0) }
    }
    var statusLine: (text: String, color: Color) {
        let s = status
        if isCancelled { return ("Cancelado", Theme.bad) }
        if s.phase == .diverted { return ("Desviado", Theme.bad) }
        let delay = s.phase.isAirborne || s.phase == .landed ? s.arrival.delayMinutes : s.departure.delayMinutes
        if snapshot == nil { return (timeKnown ? "Según la reserva" : "Hora por confirmar", .secondary) }
        if delay >= 10 { return ("\(s.phase.label) con \(durationText(Double(delay) * 60)) de retraso", Theme.late) }
        return (s.phase == .scheduled ? "A su hora" : "\(s.phase.label), a su hora", Theme.good)
    }
}

func durationText(_ t: TimeInterval) -> String {
    let m = Int((abs(t) / 60).rounded())
    return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
}
