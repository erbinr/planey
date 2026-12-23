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
                LazyVStack(spacing: 14) {
                    if sync.isRunning {
                        Label("Leyendo tu correo · \(sync.read) mensajes, \(sync.found) vuelos", systemImage: "envelope.open")
                            .font(.footnote).foregroundStyle(.secondary).contentTransition(.numericText())
                    }
                    if let e = refresher.error ?? sync.error {
                        Label(e, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.bad)
                    }
                    if !pending.isEmpty {
                        Button { reviewing = true } label: {
                            Card {
                                HStack {
                                    Image(systemName: "tray.full").foregroundStyle(Theme.apricot)
                                    Text(pending.count == 1 ? "1 vuelo por confirmar" : "\(pending.count) vuelos por confirmar").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                            }
                        }.buttonStyle(.plain)
                    }
                    ForEach(upcoming) { f in
                        NavigationLink(value: f) { FlightCard(flight: f) }.buttonStyle(.plain)
                        ConnectionStrip(flight: f, profile: profile)
                    }
                    if upcoming.isEmpty {
                        ContentUnavailableView {
                            Label("Sin vuelos próximos", systemImage: "airplane.departure")
                        } description: {
                            Text("Añade uno, carga tu tarjeta de embarque o conecta Gmail en Perfil para encontrarlos solos.")
                        } actions: {
                            Button { adding = true } label: { Text("Añadir vuelo").foregroundStyle(Theme.card) }.buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 60)
                    }
                }
                .padding(16)
            }
            .background(Theme.paper)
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
}

struct FlightCard: View {
    let flight: Flight
    var body: some View {
        let s = flight.status, line = flight.statusLine
        Card {
            HStack {
                Text("\(flight.flightNumber.spaced) · \(flight.airlineName)").lineLimit(1)
                Spacer()
                Text(flight.bestDeparture.dayLabel(flight.fromZone))
            }.font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 12) {
                endpoint(flight.from, flight.origin?.displayCity, flight.timeKnown ? flight.bestDeparture.clock(flight.fromZone) : "—", .leading)
                RouteThread(progress: s.progress(at: .now))
                endpoint(flight.to, flight.destination?.displayCity, s.arrival.best.map { $0.clock(flight.toZone) } ?? "—", .trailing)
            }
            HStack {
                Text(line.text).foregroundStyle(line.color).fontWeight(.semibold)
                Spacer()
                if s.phase.isAirborne || s.phase == .landed {
                    if let b = s.arrival.baggageBelt { Label("Cinta \(b)", systemImage: "suitcase.rolling") }
                } else if let g = s.departure.gate { Text("Puerta \(g)").bold() }
                if !(flight.passes ?? []).isEmpty { Image(systemName: "qrcode").accessibilityLabel("Con tarjeta de embarque") }
            }.font(.footnote)
        }
    }

    private func endpoint(_ code: String, _ city: String?, _ time: String, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(code).font(.figure(.title, .bold))
            Text(time).font(.callout).monospacedDigit()
            Text(city ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }.frame(minWidth: 70, alignment: side == .leading ? .leading : .trailing)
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
                HStack(spacing: 8) {
                    Image(systemName: a.result.risk.symbol).foregroundStyle(a.result.risk.color)
                    Text("\(durationText(a.result.layover)) en \(flight.to)").fontWeight(.semibold)
                    Text(a.result.risk.label).foregroundStyle(a.result.risk.color)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }.font(.footnote).padding(.horizontal, 16)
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
            }.font(.footnote)
        }
    }
}

extension ConnectionAssessment.Risk {
    var label: String { switch self { case .comfortable: "Vas bien"; case .tight: "Justa"; case .high: "En riesgo"; case .missed: "Perdida" } }
    var color: Color { switch self { case .comfortable: Theme.good; case .tight: Theme.apricot; case .high, .missed: Theme.bad } }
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
                            Text("\(f.from) → \(f.to) · \(f.flightNumber.spaced)").font(.headline)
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
