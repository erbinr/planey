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
                VStack(alignment: .leading, spacing: 0) {
                    let shown = past.filter { year == nil || $0.day.year == year }
                    if s.flights == 0 {
                        ContentUnavailableView("Sin vuelos en este periodo", systemImage: "book.closed", description: Text("Conecta Gmail en Perfil para recuperar tu histórico."))
                    } else { skies(shown); summary(s); history(shown) }
                }
            }
            .toolbar {
                Picker("Periodo", selection: $year) {
                    Text("Todo").tag(Int?.none)
                    ForEach(years, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                }
            }
            .background(Theme.mist).navigationTitle("Pasaporte")
            .navigationDestination(for: Flight.self) { FlightDetailView(flight: $0, profile: profile) }
        }
    }

    /// Todos los vuelos del periodo, uno por línea y en orden: el año visto como cielos cruzados.
    private func skies(_ flights: [Flight]) -> some View {
        let rows = Array(flights.prefix(60).reversed())
        return VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 2) { ForEach(rows) { $0.sky.frame(height: max(4, min(22, 200 / CGFloat(rows.count)))) } }
                .accessibilityElement(children: .ignore).accessibilityLabel("Los cielos de tus vuelos, del más antiguo al más reciente")
            Text(rows.count < flights.count ? "Los cielos de tus últimos \(rows.count) vuelos, de salida a llegada." : "Cada línea es un vuelo tuyo, con la luz que cruzaste de salida a llegada.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.top, 10)
        }
    }

    @ViewBuilder private func summary(_ s: PassportSummary) -> some View {
        Block {
            HStack(alignment: .top) { Fact(label: "kilómetros", value: Int(s.km).grouped, size: 30); Fact(label: "en el aire", value: "\(Int(s.duration / 3600)) h", size: 30) }
            HStack(alignment: .top) {
                Fact(label: s.flights == 1 ? "vuelo" : "vuelos", value: "\(s.flights)")
                Fact(label: s.countries.count == 1 ? "país" : "países", value: "\(s.countries.count)")
                Fact(label: "aeropuertos", value: "\(s.airports.count)")
            }
            Text(String(format: "Equivale a %.1f vueltas a la Tierra.%@", locale: Locale(identifier: "es_ES"), s.earthLaps,
                        s.estimatedDurations > 0 ? " En \(s.estimatedDurations) vuelos las horas se estiman por distancia." : "")).font(.footnote).foregroundStyle(.secondary)
        }
        Block(title: "Destinos más visitados") {
            let top = Array(s.topDestinations.prefix(6)), most = Double(top.first?.count ?? 1)
            ForEach(top) { d in
                HStack(spacing: 12) {
                    Text(d.code).font(.cockpit(18)).frame(width: 52, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AirportDatabase.shared[d.code]?.displayCity ?? d.code).font(.subheadline)
                        GeometryReader { g in Rectangle().fill(Theme.action).frame(width: g.size.width * Double(d.count) / most) }.frame(height: 4)
                    }
                    Text("\(d.count)").font(.cockpit(18)).frame(minWidth: 28, alignment: .trailing)
                }.accessibilityElement(children: .combine)
            }
        }
        Block(title: "Vuelos por mes") {
            Chart(Array(s.byMonth.enumerated()), id: \.offset) { m, n in
                BarMark(x: .value("Mes", m), y: .value("Vuelos", n), width: 14).foregroundStyle(Theme.action)
            }
            .chartXScale(domain: -0.5...11.5)
            .chartXAxis { AxisMarks(values: Array(0..<12)) { v in AxisValueLabel(["E", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"][v.as(Int.self) ?? 0], centered: false) } }
            .chartYScale(domain: 0...max(2, s.byMonth.max() ?? 0))
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine().foregroundStyle(Theme.line); AxisValueLabel() } }
            .frame(height: 130)
        }
        Block(title: "Récords") {
            if let l = s.longest { LabeledContent("Más largo", value: "\(l.flight.from)–\(l.flight.to), \(Int(l.km).grouped) km") }
            if let l = s.shortest { LabeledContent("Más corto", value: "\(l.flight.from)–\(l.flight.to), \(Int(l.km).grouped) km") }
            if let a = s.topAirlines.first { LabeledContent("Aerolínea", value: "\(Airlines.name(a.code) ?? a.code), \(a.count) \(a.count == 1 ? "vuelo" : "vuelos")") }
        }.font(.subheadline)
    }

    private func history(_ flights: [Flight]) -> some View {
        Block(title: "Historial") {
            LazyVStack(spacing: 0) {
                ForEach(flights) { f in
                    NavigationLink(value: f) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(f.from)–\(f.to)").font(.cockpit(17))
                            Spacer()
                            Text(f.bestDeparture.dayLabel(f.fromZone, year: true)).font(.subheadline).foregroundStyle(.secondary)
                        }.frame(minHeight: 44).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}
