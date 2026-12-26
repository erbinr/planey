import PlaneyCore
import SwiftData
import SwiftUI
import UserNotifications

struct ProfileSetupView: View {
    var onCreated: () -> Void = {}
    @Environment(\.modelContext) private var context
    @AppStorage(ActiveProfile.key) private var activeID = ""
    @State private var name = ""
    @State private var home: Airport?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Tu nombre, como en los billetes", text: $name).textContentType(.name)
                    NavigationLink { AirportPicker(selection: $home) } label: { LabeledContent("Aeropuerto de casa", value: home.map { "\($0.displayCity), \($0.iata)" } ?? "Elegir") }
                } footer: {
                    Text("Tus vuelos, tarjetas y conexiones se guardan en este perfil. Con el nombre distingo tus reservas de las de otras personas. Si ya usabas Planey en otro dispositivo, espera un momento: tu perfil llega por iCloud.")
                }
                Button("Crear perfil") {
                    let p = UserProfile(name: name.trimmingCharacters(in: .whitespaces), homeAirport: home?.iata)
                    context.insert(p)
                    try? context.save()
                    activeID = p.id.uuidString
                    onCreated()
                }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .scrollContentBackground(.hidden).background(Theme.mist).navigationTitle("Tu perfil")
        }
    }
}

struct ProfileView: View {
    @Bindable var profile: UserProfile
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Environment(\.modelContext) private var context
    @AppStorage(ActiveProfile.key) private var activeID = ""
    @State private var home: Airport?
    @State private var creating = false
    @State private var deleting = false
    @State private var error: String?
    @State private var connected = false
    private var sync: GmailSync { .shared }

    var body: some View {
        NavigationStack {
            Form {
                Section("Perfil") {
                    TextField("Nombre", text: $profile.name)
                    NavigationLink { AirportPicker(selection: $home) } label: { LabeledContent("Aeropuerto de casa", value: home.map { "\($0.displayCity), \($0.iata)" } ?? "Elegir") }
                    LabeledContent("Vuelos guardados", value: "\(profile.allFlights.count)")
                }
                Section {
                    if connected {
                        LabeledContent("Cuenta", value: profile.gmailAddress ?? "Conectada")
                        if sync.isRunning { LabeledContent("Leyendo…", value: "\(sync.read) mensajes") } else {
                            Button("Buscar vuelos ahora") { Task { await sync.sync(profile, context: context) } }
                            Button("Releer todo el histórico") {
                                profile.gmailLastSync = nil
                                (profile.mails ?? []).forEach(context.delete)
                                try? context.save()
                                Task { await sync.sync(profile, context: context) }
                            }
                        }
                        Button("Desconectar Gmail", role: .destructive) { Task { await GmailAuth.shared.disconnect(profile); connected = false } }
                    } else {
                        Button("Conectar Gmail", systemImage: "envelope") {
                            Task {
                                do { try await GmailAuth.shared.connect(profile); connected = true; await sync.sync(profile, context: context) }
                                catch { self.error = error.localizedDescription }
                            }
                        }
                    }
                    if let e = error ?? sync.error { Text(e).font(.footnote).foregroundStyle(Theme.bad) }
                } header: { Text("Correo") } footer: { Text("Acceso de solo lectura. Los mensajes se analizan en este iPhone y no se guardan ni se envían a ningún sitio.") }
                Section("Hora de salir") {
                    Picker("Cómo vas", selection: $profile.transport) { ForEach(Transport.allCases) { Label($0.label, systemImage: $0.symbol).tag($0.rawValue) } }
                    Stepper("Sin pasaportes: \(profile.leadShort) min antes", value: $profile.leadShort, in: 45...240, step: 15)
                    Stepper("Con pasaportes: \(profile.leadLong) min antes", value: $profile.leadLong, in: 60...300, step: 15)
                    Toggle("Suelo facturar maleta", isOn: $profile.checkedBag)
                    Stepper("Margen extra en conexiones: \(profile.connectionMargin) min", value: $profile.connectionMargin, in: 0...120, step: 10)
                }
                Section { NavigationLink("Datos de vuelo y avisos") { DataSourceView() } }
                Section("Perfiles") {
                    ForEach(profiles) { p in
                        Button { activeID = p.id.uuidString } label: {
                            HStack { Text(p.name); Spacer(); if p.id == profile.id { Image(systemName: "checkmark") } }
                        }
                    }
                    Button("Añadir perfil", systemImage: "person.badge.plus") { creating = true }
                    Button("Eliminar este perfil", role: .destructive) { deleting = true }
                }
            }
            .scrollContentBackground(.hidden).background(Theme.mist).navigationTitle("Perfil")
            .onAppear { connected = GmailAuth.shared.isConnected(profile); home = profile.homeAirport.flatMap { AirportDatabase.shared[$0] } }
            .onChange(of: home) { _, new in profile.homeAirport = new?.iata }
            .sheet(isPresented: $creating) { ProfileSetupView { creating = false } }
            .confirmationDialog("Se borrarán el perfil de \(profile.name) y sus \(profile.allFlights.count) vuelos en todos tus dispositivos.", isPresented: $deleting, titleVisibility: .visible) {
                Button("Eliminar perfil", role: .destructive) { Task { await delete() } }
            }
        }
    }

    private func delete() async {
        await GmailAuth.shared.disconnect(profile)
        for f in profile.allFlights { await PushBackend.shared.untrack(f.id); await LiveActivities.end(f.id) }
        activeID = profiles.first { $0.id != profile.id }?.id.uuidString ?? ""
        context.delete(profile)
        try? context.save()
    }
}

struct DataSourceView: View {
    @State private var provider = AppSettings.provider
    @State private var key = ""
    @State private var secret = ""
    @AppStorage("workerURL") private var workerURL = ""
    @State private var saved = false

    var body: some View {
        Form {
            Picker("Fuente", selection: $provider) { ForEach(FlightDataProvider.allCases) { Text($0.label).tag($0) } }.pickerStyle(.inline)
            if provider == .worker {
                Section {
                    TextField("https://planey.ejemplo.workers.dev", text: $workerURL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(AppSettings.workerSecret == nil ? "Secreto" : "Secreto guardado", text: $secret)
                } footer: { Text("El Worker vigila tus vuelos con la app cerrada y envía los avisos.") }
            } else {
                Section { SecureField(AppSettings.flightKey == nil ? "Clave de la API" : "Clave guardada", text: $key) }
                footer: { Text("Con la clave directa los datos se actualizan al abrir la app, sin avisos push.") }
            }
            Button(saved ? "Guardado" : "Guardar") {
                AppSettings.provider = provider
                if !key.isEmpty { Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: "flightKey"); key = "" }
                if !secret.isEmpty { Keychain.set(secret.trimmingCharacters(in: .whitespacesAndNewlines), for: "workerSecret"); secret = "" }
                saved = true
                if provider == .worker { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
                UIApplication.shared.registerForRemoteNotifications() // vuelve a enviar el token al Worker recién configurado
            }
            Section("Fuentes") {
                Text("Vuelos: AeroDataBox. Posición: adsb.lol (ODbL). Tiempo: Open-Meteo (CC BY 4.0) y Aviation Weather Center. Aeropuertos: OurAirports.").font(.footnote)
            }
        }
        .scrollContentBackground(.hidden).background(Theme.mist).navigationTitle("Datos y avisos").navigationBarTitleDisplayMode(.inline)
    }
}
