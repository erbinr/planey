import Charts
import MapKit
import PlaneyCore
import SwiftUI

struct PassportView: View {
    let profile: UserProfile
    @State private var year: Int? = LocalDate(.now, in: .current).year

    private var past: [Flight] { profile.allFlights.filter { !$0.needsReview && !$0.isCancelled && $0.isPast }.sorted { $0.bestDeparture > $1.bestDeparture } }

    var body: some View {
        let past = past
        let s = PassportSummary.make(past.map(\.flown), year: year, home: profile.homeAirport)
        let years = Set(past.map(\.day.year)).union([LocalDate(.now, in: .current).year]).sorted(by: >)
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(profile.name).font(.figure(.title2, .bold))
                            if let h = profile.homeAirport { Text("Base en \(AirportDatabase.shared[h]?.displayCity ?? h)").font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Picker("Periodo", selection: $year) {
                            Text("Todo").tag(Int?.none)
                            ForEach(years, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                        }
                    }
                    if s.flights == 0 {
                        ContentUnavailableView("Sin vuelos en este periodo", systemImage: "book.closed", description: Text("Conecta Gmail en Perfil para recuperar tu histórico."))
                    } else { summary(s); history(past.filter { year == nil || $0.day.year == year }) }
                }.padding(16)
            }
            .background(Theme.paper).navigationTitle("Pasaporte")
            .navigationDestination(for: Flight.self) { FlightDetailView(flight: $0, profile: profile) }
        }
    }

    @ViewBuilder private func summary(_ s: PassportSummary) -> some View {
        Card {
            Text("\(Int(s.km).formatted()) km").font(.figure(.largeTitle, .bold)).foregroundStyle(Theme.apricot)
            Text(String(format: "%.1f vueltas a la Tierra", locale: Locale(identifier: "es_ES"), s.earthLaps)).font(.footnote).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 12) {
                GridRow { stat("\(s.flights)", "vuelos"); stat("\(Int(s.duration / 3600)) h", "en el aire") }
                GridRow { stat("\(s.countries.count)", "países"); stat("\(s.airports.count)", "aeropuertos") }
            }
            if s.estimatedDurations > 0 { Text("En \(s.estimatedDurations) vuelos las horas se estiman por distancia.").font(.caption2).foregroundStyle(.secondary) }
        }
        Card(title: "Destinos más visitados", symbol: "mappin.and.ellipse") {
            LazyVGrid(columns: [.init(.adaptive(minimum: 92), spacing: 12)], spacing: 12) {
                ForEach(Array(s.topDestinations.prefix(9).enumerated()), id: \.element.id) { i, d in Stamp(code: d.code, count: d.count, tilt: [-5, 3, -2, 6, -4][i % 5]) }
            }
        }
        Card(title: "Vuelos por mes", symbol: "calendar") {
            Chart(Array(s.byMonth.enumerated()), id: \.offset) { m, n in
                BarMark(x: .value("Mes", String(["E", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"][m]) + String(repeating: "\u{200B}", count: m)), y: .value("Vuelos", n), width: .ratio(0.6))
                    .foregroundStyle(Theme.petrol).cornerRadius(4)
            }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }.frame(height: 130)
        }
        Card(title: "Récords", symbol: "trophy") {
            if let l = s.longest { LabeledContent("Más largo", value: "\(l.flight.from) → \(l.flight.to), \(Int(l.km).formatted()) km") }
            if let l = s.shortest { LabeledContent("Más corto", value: "\(l.flight.from) → \(l.flight.to), \(Int(l.km).formatted()) km") }
            if let a = s.topAirlines.first { LabeledContent("Aerolínea", value: "\(Airlines.name(a.code) ?? a.code), \(a.count)") }
        }.font(.subheadline)
    }

    private func history(_ flights: [Flight]) -> some View {
        Card(title: "Historial", symbol: "list.bullet") {
            LazyVStack(spacing: 0) {
                ForEach(flights) { f in
                    NavigationLink(value: f) {
                        HStack {
                            Text("\(f.from) → \(f.to)").font(.figure(.headline))
                            Spacer()
                            VStack(alignment: .trailing) { Text(f.flightNumber.spaced); Text(f.bestDeparture.dayLabel(f.fromZone, year: true)) }.font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 8).contentShape(.rect)
                    }.buttonStyle(.plain)
                    if f.id != flights.last?.id { Divider() }
                }
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) { Text(value).font(.figure(.title2, .bold)); Text(label).font(.caption).foregroundStyle(.secondary) }
    }
}

/// Sello de tinta con la forma derivada del código, para que cada destino tenga siempre el mismo.
private struct Stamp: View {
    let code: String, count: Int, tilt: Double
    var body: some View {
        let seed = code.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        let ink = [Theme.petrol, Theme.apricot, Theme.good][seed % 3]
        let shape = seed % 2 == 0 ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 14))
        VStack(spacing: 0) {
            Text(AirportDatabase.shared[code]?.countryCode ?? "").font(.caption2)
            Text(code).font(.figure(.title3, .bold))
            Text(count == 1 ? "1 vez" : "\(count) veces").font(.caption2)
        }
        .foregroundStyle(ink).frame(width: 84, height: 84)
        .overlay { shape.stroke(ink, lineWidth: 2) }
        .overlay { shape.inset(4).stroke(ink.opacity(0.5), style: .init(lineWidth: 1, dash: [3, 2])) }
        .rotationEffect(.degrees(tilt))
        .accessibilityElement().accessibilityLabel("\(AirportDatabase.shared[code]?.displayCity ?? code), \(count)")
    }
}

private extension AnyShape {
    func inset(_ d: CGFloat) -> some Shape { InsetShape(base: self, d: d) }
}
private struct InsetShape: Shape {
    let base: AnyShape, d: CGFloat
    func path(in rect: CGRect) -> Path { base.path(in: rect.insetBy(dx: d, dy: d)) }
}
