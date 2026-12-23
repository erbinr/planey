import PlaneyCore
import SwiftData
import SwiftUI

struct FlightsView: View {
    let profile: UserProfile
    @Binding var opened: Flight?
    @Environment(\.modelContext) private var context
    @State private var adding = false
    @State private var reviewing = false
    private var sync: GmailSync { .shared }
    private var refresher: Refresher { .shared }

    private var upcoming: [Flight] { profile.allFlights.filter { !$0.needsReview && !$0.isPast }.sorted { $0.bestDeparture < $1.bestDeparture } }
    private var pending: [Flight] { profile.allFlights.filter(\.needsReview) }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if sync.isRunning {
                        notice("Leyendo tu correo: \(sync.read) mensajes, \(sync.found) vuelos", "envelope.open", .secondary).contentTransition(.numericText())
                    }
                    if let e = refresher.error ?? sync.error { notice(e, "exclamationmark.triangle", Theme.bad) }
                    if !pending.isEmpty {
                        Button { reviewing = true } label: {
                            HStack {
                                Text(pending.count == 1 ? "Hay 1 vuelo por confirmar" : "Hay \(pending.count) vuelos por confirmar")
                                Spacer()
                                Text("Revisar").fontWeight(.semibold).foregroundStyle(Theme.action)
                            }.font(.subheadline).padding(.horizontal, 20).frame(minHeight: 48).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                    ForEach(upcoming) { f in
                        NavigationLink(value: f) { if f.id == upcoming.first?.id { NextFlight(flight: f) } else { FlightRow(flight: f) } }.buttonStyle(.plain)
                        ConnectionStrip(flight: f, profile: profile)
                    }
                    if upcoming.isEmpty { empty }
                }
                .padding(.bottom, 24)
            }
            .background(Theme.mist)
            .navigationTitle("Vuelos")
            .navigationDestination(for: Flight.self) { FlightDetailView(flight: $0, profile: profile) }
            .navigationDestination(item: $opened) { FlightDetailView(flight: $0, profile: profile) }
            .toolbar { Button("Añadir", systemImage: "plus") { adding = true } }
            .refreshable {
                await refresher.refresh(profile, context: context, force: true)
                await sync.sync(profile, context: context)
            }
            .sheet(isPresented: $adding) { AddFlightView(profile: profile) { opened = $0 } }
            .sheet(isPresented: $reviewing) { ReviewView(profile: profile) }
        }
    }

    private func notice(_ text: String, _ symbol: String, _ color: Color) -> some View {
        Label(text, systemImage: symbol).font(.footnote).foregroundStyle(color).padding(.horizontal, 20).padding(.vertical, 8)
    }

    /// Vacío, pero ya con la firma: el cielo de hoy donde está el usuario.
    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            let home = profile.homeAirport ?? "MAD", start = Calendar.current.startOfDay(for: .now)
            LinearGradient(colors: (0...24).map { SkyColor.at(Sky.sunAltitude(at: AirportDatabase.shared[home]!.coordinate, start.addingTimeInterval(Double($0) * 3600))) },
                           startPoint: .leading, endPoint: .trailing).frame(height: 150).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text("Añade tu próximo vuelo").font(.title2.weight(.semibold))
                Text("Escribe el número, carga la tarjeta de embarque o conecta Gmail en Perfil para que aparezcan solos.").foregroundStyle(.secondary)
                Button { adding = true } label: { ActionLabel(title: "Añadir vuelo", symbol: "plus") }.padding(.top, 8)
            }.padding(.horizontal, 20)
        }
    }
}

/// El próximo vuelo ocupa todo el ancho: su cielo, las dos horas y qué buscar ahora.
struct NextFlight: View {
    let flight: Flight
    var body: some View {
        let line = flight.statusLine
        VStack(alignment: .leading, spacing: 0) {
            flight.sky(progressAt: .now).frame(height: 150)
            VStack(alignment: .leading, spacing: 14) {
                RouteTimes(flight: flight, codeSize: 40, timeSize: 22)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.text).fontWeight(.semibold).foregroundStyle(line.color)
                        Text("\(flight.flightNumber.spaced) de \(flight.airlineName), \(flight.bestDeparture.dayLabel(flight.fromZone))").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    flight.sign
                }
            }
            .padding(20)
        }
        .background(Theme.raised).contentShape(.rect)
    }
}

/// El resto de vuelos: una fila con su cielo en miniatura.
struct FlightRow: View {
    let flight: Flight
    var showsYear = false
    var body: some View {
        let line = flight.statusLine
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(flight.bestDeparture.dayLabel(flight.fromZone, year: showsYear)).font(.subheadline.weight(.semibold))
                Spacer()
                Text(flight.flightNumber.spaced).font(.cockpit(14, bold: false, relativeTo: .footnote)).foregroundStyle(.secondary)
            }
            RouteTimes(flight: flight, codeSize: 24, timeSize: 16)
            flight.sky.frame(height: 6)
            HStack { Text(line.text).font(.footnote).foregroundStyle(line.color); Spacer(); flight.sign }
        }
        .padding(.horizontal, 20).padding(.vertical, 18).contentShape(.rect)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 20) }
    }
}

struct RouteTimes: View {
    let flight: Flight
    let codeSize: CGFloat, timeSize: CGFloat
    var body: some View {
        let s = flight.status
        HStack(alignment: .top) {
            side(flight.from, flight.origin?.displayCity, s.departure, flight.fromZone, .leading)
            Spacer(minLength: 16)
            side(flight.to, flight.destination?.displayCity, s.arrival, flight.toZone, .trailing)
        }
    }
    private func side(_ code: String, _ city: String?, _ m: FlightStatusSnapshot.Movement, _ zone: TimeZone, _ edge: HorizontalAlignment) -> some View {
        VStack(alignment: edge, spacing: 2) {
            Text(code).font(.cockpit(codeSize, relativeTo: .title))
            Text(city ?? "").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            Text(m.best.map { $0.clock(zone) } ?? "Sin hora").font(.cockpit(timeSize, bold: false, relativeTo: .body))
                .foregroundStyle(m.delayMinutes >= 10 ? Theme.late : Theme.ink)
        }.accessibilityElement(children: .combine)
    }
}

/// Franja entre dos vuelos: la conexión enlazada o la propuesta de enlazarla.
struct ConnectionStrip: View {
    let flight: Flight
    let profile: UserProfile
    @Environment(\.modelContext) private var context
    @State private var editing: FlightConnection?

    var body: some View {
        if let link = profile.links.first(where: { $0.firstID == flight.id }), let a = FlightStore.assess(link, in: profile) {
            Button { editing = link } label: {
                HStack(spacing: 10) {
                    Image(systemName: a.result.risk.symbol).foregroundStyle(a.result.risk.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Escala de \(durationText(a.result.layover)) en \(flight.destination?.displayCity ?? flight.to)").fontWeight(.semibold)
                        Text(a.result.risk.label).foregroundStyle(a.result.risk.color)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .font(.subheadline).padding(.horizontal, 20).frame(minHeight: 64).contentShape(.rect)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 20) }
            }
            .buttonStyle(.plain)
            .sheet(item: $editing) { ConnectionView(link: $0, profile: profile) }
        } else if let next = FlightStore.suggestedConnection(for: flight, in: profile) {
            Button("Enlazar con \(next.flightNumber.spaced) como conexión", systemImage: "link.badge.plus") {
                // Misma reserva solo si el localizador coincide; ante la duda, el caso más exigente.
                let same = flight.confirmation != nil && flight.confirmation == next.confirmation
                let link = FlightConnection(first: flight, second: next, mode: same ? .protected : .selfTransfer, profile: profile)
                context.insert(link)
                try? context.save()
            }.font(.subheadline).padding(.horizontal, 20).frame(minHeight: 52)
        }
    }
}

extension ConnectionAssessment.Risk {
    var label: String { switch self { case .comfortable: "Con margen"; case .tight: "Vas justo"; case .high: "Puedes perderla"; case .missed: "No llegas" } }
    var color: Color { switch self { case .comfortable: Theme.good; case .tight: Theme.late; case .high, .missed: Theme.bad } }
    var symbol: String {
        switch self { case .comfortable: "checkmark.circle.fill"; case .tight: "clock.badge.exclamationmark"; case .high, .missed: "exclamationmark.triangle.fill" }
    }
}

struct ConnectionView: View {
    @Bindable var link: FlightConnection
    let profile: UserProfile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    var body: some View {
        NavigationStack {
            Form {
                if let a = FlightStore.assess(link, in: profile) {
                    Section {
                        LabeledContent("Tiempo de escala", value: durationText(a.result.layover))
                        LabeledContent("Tiempo que necesitas", value: durationText(a.result.required))
                        LabeledContent("Valoración") {
                            Label(a.result.risk.label, systemImage: a.result.risk.symbol).foregroundStyle(a.result.risk.color)
                        }
                    } footer: { Text("Estimación orientativa con las horas actuales de los dos vuelos. No sustituye al mínimo oficial del aeropuerto.") }
                    if let o = a.result.outside {
                        Section("Fuera del aeropuerto") {
                            LabeledContent("Tiempo libre", value: durationText(o.duration))
                            LabeledContent("Sales hacia las", value: o.start.clock(a.first.toZone))
                            LabeledContent("Vuelve antes de las", value: o.end.clock(a.second.fromZone))
                        }
                    }
                    Section("Qué se ha contado") { ForEach(a.result.reasons, id: \.self) { Text($0) } }
                }
                Section {
                    Picker("Tipo", selection: $link.mode) { ForEach(LayoverMode.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) } }
                        .pickerStyle(.inline).labelsHidden()
                } header: { Text("Cómo vas a hacer la escala") } footer: { Text(link.layoverMode.explanation) }
                Section {
                    Button("Quitar conexión", role: .destructive) { context.delete(link); try? context.save(); dismiss() }
                }
            }
            .navigationTitle("Conexión").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { try? context.save(); dismiss() } }
        }
    }
}

/// Vuelos leídos de texto libre o a nombre de otra persona.
struct ReviewView: View {
    let profile: UserProfile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    private var pending: [Flight] { profile.allFlights.filter(\.needsReview).sorted { $0.bestDeparture > $1.bestDeparture } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(pending) { f in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) { Text("\(f.from)–\(f.to)").font(.cockpit(20)); Text(f.flightNumber.spaced).foregroundStyle(.secondary) }
                            Text(f.bestDeparture.dayLabel(f.fromZone, year: true)).font(.subheadline)
                            if let p = f.passenger { Text(p).font(.caption).foregroundStyle(.secondary) }
                        }
                        .swipeActions(edge: .leading) { Button("Es mío", systemImage: "checkmark") { f.needsReview = false; try? context.save() }.tint(Theme.good) }
                        .swipeActions(edge: .trailing) { Button("Descartar", systemImage: "trash", role: .destructive) { FlightStore.dismiss(f, context: context) } }
                    }
                } footer: { Text("Desliza a la derecha para confirmar o a la izquierda para descartar.") }
            }
            .navigationTitle("Por confirmar").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Confirmar todos") { pending.forEach { $0.needsReview = false }; try? context.save(); dismiss() }.disabled(pending.isEmpty)
                }
            }
        }
    }
}
