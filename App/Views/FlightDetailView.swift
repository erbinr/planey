import MapKit
import PlaneyCore
import SwiftData
import SwiftUI

struct FlightDetailView: View {
    @Bindable var flight: Flight
    let profile: UserProfile
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showingPass: BoardingPass?
    @State private var confirmingDelete = false
    @State private var linking = false

    var body: some View {
        let s = flight.status, line = flight.statusLine
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    let sky = flight.sky(progressAt: .now)
                    sky.frame(height: 190)
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.text).font(.title3.weight(.semibold)).foregroundStyle(line.color)
                                if !sky.altitudes.isEmpty { Text(Sky.describe(sky.altitudes)).font(.footnote).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 12)
                            flight.sign
                        }
                        HStack(alignment: .top) {
                            TimeBlock(code: flight.from, movement: s.departure, zone: flight.fromZone, city: flight.origin?.displayCity, alignment: .leading)
                            Spacer(minLength: 16)
                            TimeBlock(code: flight.to, movement: s.arrival, zone: flight.toZone, city: flight.destination?.displayCity, alignment: .trailing)
                        }
                        ForEach(flight.passes ?? []) { p in
                            Button { showingPass = p } label: { ActionLabel(title: "Tarjeta de embarque\(p.seat.map { ", asiento \($0)" } ?? "")", symbol: "qrcode") }.buttonStyle(.plain)
                        }
                        if let at = flight.snapshotAt {
                            Text("Actualizado \(at.formatted(.relative(presentation: .named).locale(Locale(identifier: "es_ES"))))").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(20)
                }.background(Theme.raised)

                LeaveCard(flight: flight, profile: profile)
                Block(title: "En \(flight.origin?.displayCity ?? flight.from)") {
                    HStack(alignment: .top) { Fact(label: "Terminal", value: s.departure.terminal); Fact(label: "Puerta", value: s.departure.gate); Fact(label: "Mostrador", value: s.departure.checkInDesk) }
                }
                if let inbound = flight.inbound, !s.phase.isAirborne, !s.phase.isFinal { InboundCard(inbound: inbound, zone: flight.fromZone) }
                if s.icao24 != nil || s.phase.isAirborne { LiveMap(flights: [flight]).frame(height: 300) }
                Block(title: "En \(flight.destination?.displayCity ?? flight.to)") {
                    HStack(alignment: .top) { Fact(label: "Terminal", value: s.arrival.terminal); Fact(label: "Puerta", value: s.arrival.gate); Fact(label: "Cinta", value: s.arrival.baggageBelt) }
                    if s.arrival.baggageBelt == nil { Text("La cinta suele publicarse al aterrizar, y no todos los aeropuertos la comparten.").font(.footnote).foregroundStyle(.secondary) }
                }
                ConnectionStrip(flight: flight, profile: profile)
                if let a = flight.origin, flight.timeKnown { WeatherCard(title: "Tiempo al salir de", airport: a, date: flight.bestDeparture) }
                if let a = flight.destination, flight.timeKnown { WeatherCard(title: "Tiempo al llegar a", airport: a, date: flight.bestArrival) }
                Block(title: "Reserva") {
                    row("Vuelo", "\(flight.flightNumber.spaced) de \(flight.airlineName)")
                    row("Localizador", flight.confirmation)
                    row("Pasajero", flight.passenger)
                    row("Asiento", flight.seat)
                    row("Clase", flight.cabin)
                    row("Avión", [s.aircraftModel, s.registration].compactMap { $0 }.joined(separator: ", "))
                    if let km = AirportDatabase.shared.distanceKm(flight.from, flight.to) { row("Distancia", "\(Int(km).grouped) km") }
                }
            }
        }
        .background(Theme.mist)
        .navigationTitle(flight.flightNumber.spaced).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("Más", systemImage: "ellipsis.circle") {
                Button("Enlazar como conexión…", systemImage: "link") { linking = true }
                Button("Eliminar vuelo", systemImage: "trash", role: .destructive) { confirmingDelete = true }
            }
        }
        .refreshable { await Refresher.shared.update(flight, force: true); try? context.save() }
        .task {
            #if DEBUG
            if Demo.isOn { if UserDefaults.standard.bool(forKey: "pass") { showingPass = flight.passes?.first }; return }
            #endif
            await Refresher.shared.update(flight, force: false)
            await LeavePlanner.shared.update(flight, profile: profile)
        }
        .fullScreenCover(item: $showingPass) { PassView(pass: $0, flight: flight) }
        .sheet(isPresented: $linking) { LinkPicker(flight: flight, profile: profile) }
        .confirmationDialog("¿Eliminar este vuelo y sus tarjetas?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Eliminar", role: .destructive) {
                let id = flight.id
                dismiss()
                FlightStore.delete(flight, context: context)
                Task { await LiveActivities.end(id) }
            }
        }
    }

    @ViewBuilder private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty { LabeledContent(label, value: value).font(.subheadline).textSelection(.enabled) }
    }
}

/// Hora local del aeropuerto y, si es distinta, la equivalente donde está el teléfono.
private struct TimeBlock: View {
    let code: String, movement: FlightStatusSnapshot.Movement, zone: TimeZone, city: String?, alignment: HorizontalAlignment
    var body: some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(code).font(.cockpit(36, relativeTo: .largeTitle))
            Text(city ?? "").font(.footnote).foregroundStyle(.secondary)
            if let best = movement.best {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let s = movement.scheduled, abs(movement.delayMinutes) >= 5 {
                        Text(s.clock(zone)).strikethrough().font(.cockpit(14, bold: false, relativeTo: .footnote)).foregroundStyle(.secondary).accessibilityLabel("Prevista a las \(s.clock(zone))")
                    }
                    Text(best.clock(zone)).font(.cockpit(24, relativeTo: .title2)).foregroundStyle(movement.delayMinutes >= 10 ? Theme.late : Theme.ink)
                }.padding(.top, 6)
                Text(best.dayLabel(zone)).font(.footnote)
                if zone.secondsFromGMT(for: best) != TimeZone.current.secondsFromGMT(for: best) {
                    Text("\(best.clock(.current)) en tu hora").font(.caption).foregroundStyle(.secondary)
                }
            } else { Text("Sin hora").font(.cockpit(20, bold: false)).padding(.top, 6) }
            TimelineView(.everyMinute) { t in Text("Allí son las \(t.date.clock(zone))").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct LeaveCard: View {
    let flight: Flight, profile: UserProfile
    var body: some View {
        if let state = LeavePlanner.shared.states[flight.id] {
            Block(title: "Camino al aeropuerto") {
                switch state {
                case .idle, .locating: HStack { ProgressView(); Text("Calculando desde donde estás…").font(.footnote) }
                case .ready(let p):
                    Text(p.leaveAt > .now ? "Sal a las \(p.leaveAt.clock(.current))" : "Sal ya").font(.cockpit(26, relativeTo: .title2))
                        .foregroundStyle(p.leaveAt > .now ? Theme.ink : Theme.bad)
                    Text("\(durationText(p.travelTime)) de trayecto para estar allí a las \(p.beAtAirport.clock(flight.fromZone)). Cuenta desde la hora programada, no desde el retraso.")
                        .font(.footnote).foregroundStyle(.secondary)
                case .denied: Text("Activa la ubicación en Ajustes para calcularlo.").font(.footnote)
                case .tooFar: Text("Estás lejos de este aeropuerto. Lo calcularé cuando te acerques.").font(.footnote)
                case .failed: Text("No he podido calcular la ruta. Vuelve a abrir la app para reintentarlo.").font(.footnote)
                }
            }
        }
    }
}

private struct InboundCard: View {
    let inbound: InboundAssessment, zone: TimeZone
    var body: some View {
        let f = inbound.flight
        Block(title: "Tu avión viene de \(AirportDatabase.shared[f.departure.airport]?.displayCity ?? f.departure.airport)") {
            Text("\(f.number), \(f.phase.label.lowercased())\(f.arrival.best.map { ". \(f.phase == .landed ? "Llegó" : "Llega") a las \($0.clock(zone))." } ?? "")").font(.subheadline)
            if inbound.isEarlyWarning {
                Label("Con esa llegada, tu salida se retrasaría unos \(durationText(inbound.impliedDelay)), aunque la aerolínea aún no lo ha anunciado.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(Theme.late)
            } else { Text("Llega con margen para tu vuelo.").font(.footnote).foregroundStyle(Theme.good) }
        }
    }
}

struct WeatherCard: View {
    let title: String, airport: Airport, date: Date
    @State private var report: WeatherReport?
    @State private var failed = false
    @State private var showingTAF = false

    var body: some View {
        Group {
            if let report {
                Block(title: "\(title) \(airport.displayCity)") {
                    if let p = report.point {
                        let d = WeatherAnalysis.describe(code: p.code)
                        HStack(spacing: 14) {
                            Image(systemName: d.symbol).symbolRenderingMode(.multicolor).font(.largeTitle)
                            Text("\(Int(p.temperature.rounded()))°").font(.cockpit(34, relativeTo: .largeTitle))
                            VStack(alignment: .leading) {
                                Text(d.text).fontWeight(.semibold)
                                Text("Viento \(Int(p.wind)) km/h\(p.precipitationProbability.map { ", lluvia \(Int($0)) %" } ?? "")").foregroundStyle(.secondary)
                            }.font(.footnote)
                        }
                    } else { Text("Aún no hay previsión para esa hora.").font(.footnote) }
                    ForEach(report.events) { e in
                        Label {
                            VStack(alignment: .leading, spacing: 2) { Text(e.title).fontWeight(.semibold); Text(e.detail).foregroundStyle(.secondary) }
                        } icon: { Image(systemName: e.symbol).foregroundStyle(e.severity == .warning ? Theme.late : Theme.action) }
                            .font(.footnote)
                    }
                    if let taf = report.taf {
                        DisclosureGroup(report.hazards.isEmpty ? "Parte oficial del aeropuerto" : "Parte oficial: \(report.hazards.joined(separator: ", "))", isExpanded: $showingTAF) {
                            Text(taf).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.font(.footnote)
                    }
                }
            } else if failed {
                Block(title: "\(title) \(airport.displayCity)") { Text("Sin conexión con el servicio del tiempo.").font(.footnote) }
            }
        }
        .task(id: date) {
            do { report = try await WeatherService.shared.report(for: airport, at: date); failed = false } catch { failed = report == nil }
        }
    }
}

/// Elegir a mano el vuelo que sigue, aunque la app no lo haya propuesto.
private struct LinkPicker: View {
    let flight: Flight, profile: UserProfile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var mode = LayoverMode.protected

    var body: some View {
        let options = profile.allFlights.filter { $0.id != flight.id && !$0.needsReview && $0.bestDeparture > flight.bestDeparture }.sorted { $0.bestDeparture < $1.bestDeparture }
        NavigationStack {
            Form {
                Picker("Tipo de escala", selection: $mode) { ForEach(LayoverMode.allCases, id: \.self) { Text($0.label).tag($0) } }
                Section("Vuelo siguiente") {
                    ForEach(options.prefix(20)) { f in
                        Button("\(f.from)–\(f.to), \(f.flightNumber.spaced), \(f.bestDeparture.dayLabel(f.fromZone))") {
                            for old in profile.links where old.firstID == flight.id { context.delete(old) }
                            context.insert(FlightConnection(first: flight, second: f, mode: mode, profile: profile))
                            try? context.save()
                            dismiss()
                        }
                    }
                    if options.isEmpty { Text("No hay vuelos posteriores guardados.") }
                }
            }
            .navigationTitle("Enlazar conexión").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancelar") { dismiss() } }
        }
    }
}
