import MapKit
import PlaneyCore
import SwiftUI

struct LiveMapView: View {
    let profile: UserProfile
    /// Vuelos por llegar: los que están en el aire y los próximos, cuyo avión puede estar todavía en otra ruta.
    private var flights: [Flight] {
        profile.allFlights.filter { !$0.needsReview && !$0.isPast && !$0.isCancelled && $0.status.phase != .landed }
            .sorted { $0.bestDeparture < $1.bestDeparture }.prefix(6).map { $0 }
    }
    var body: some View {
        NavigationStack {
            LiveMap(flights: flights).navigationTitle("En vivo").navigationBarTitleDisplayMode(.inline)
                .overlay { if flights.isEmpty { ContentUnavailableView("Sin vuelos por llegar", systemImage: "map", description: Text("Aquí verás tu avión en cuanto tengas un vuelo próximo.")).background(Theme.mist) } }
        }
    }
}

struct LiveMap: View {
    let flights: [Flight]
    @State private var positions: [UUID: AircraftPosition] = [:]
    @State private var camera = MapCameraPosition.automatic

    struct Fix { let coordinate: Coordinate, track: Double, note: String, live: Bool }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            // Sin giro: el icono del avión se orienta respecto al norte.
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                ForEach(flights) { f in
                    if let a = f.origin, let b = f.destination {
                        MapPolyline(coordinates: [a.coordinate.cl, b.coordinate.cl], contourStyle: .geodesic)
                            .stroke(Theme.ink.opacity(0.75), style: .init(lineWidth: 2, lineCap: .round, dash: [2, 7]))
                        Annotation(a.iata, coordinate: a.coordinate.cl) { Circle().fill(Theme.ink).frame(width: 8, height: 8) }
                        Annotation(b.iata, coordinate: b.coordinate.cl) { Circle().fill(Theme.ink).frame(width: 8, height: 8) }
                    }
                    if let fix = fix(f, at: t.date) {
                        Annotation("\(f.flightNumber.spaced), \(fix.note)", coordinate: fix.coordinate.cl) {
                            // El símbolo apunta al este; el rumbo se mide desde el norte.
                            // Relleno amarillo si la posición es real; hueco si es estimada.
                            Image(systemName: "airplane").font(.headline).foregroundStyle(fix.live ? Theme.signInk : Theme.ink)
                                .rotationEffect(.degrees(fix.track - 90)).frame(width: 34, height: 34)
                                .background(fix.live ? Theme.sign : Theme.raised, in: .circle)
                                .overlay { Circle().stroke(Theme.ink, style: .init(lineWidth: 1.5, dash: fix.live ? [] : [3, 3])) }
                                .accessibilityLabel("Avión del \(f.flightNumber.spaced), \(fix.note)")
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { legend }
        .task(id: flights.map(\.id)) { await poll() }
    }

    @ViewBuilder private var legend: some View {
        if let f = flights.first {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption(f)).font(.subheadline.weight(.semibold))
                if let p = positions[f.id], !p.onGround {
                    Text([p.altitudeMeters.map { "\(Int($0).grouped) m" }, p.groundSpeedKmh.map { "\(Int($0)) km/h" }].compactMap { $0 }.joined(separator: "   ")).font(.cockpit(18))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 12).background(Theme.raised)
        }
    }

    private func caption(_ f: Flight) -> String {
        if f.status.phase.isAirborne { return "\(f.flightNumber.spaced) en vuelo a \(f.destination?.displayCity ?? f.to)" }
        if let p = positions[f.id] { return p.onGround ? "El avión de tu \(f.flightNumber.spaced) está en tierra" : "El avión de tu \(f.flightNumber.spaced), en otro vuelo" }
        return f.status.icao24 == nil ? "\(f.flightNumber.spaced): avión aún sin asignar" : "\(f.flightNumber.spaced): sin señal del avión"
    }

    /// Posición real si la hay; si el vuelo está en el aire sin señal (océano), la estimada por horario, marcada como tal.
    private func fix(_ f: Flight, at now: Date) -> Fix? {
        let s = f.status
        let known = [positions[f.id], s.position].compactMap { $0 }.max { $0.reportedAt < $1.reportedAt }
        if let p = known, now.timeIntervalSince(p.reportedAt) < 600 {
            let age = Int(now.timeIntervalSince(p.reportedAt))
            return Fix(coordinate: p.projected(to: now), track: p.track ?? 0, note: p.onGround ? "en tierra" : age < 60 ? "en vivo" : "hace \(age / 60) min", live: true)
        }
        guard s.phase.isAirborne, s.phase != .diverted, let a = f.origin?.coordinate, let b = f.destination?.coordinate else { return nil }
        let here = Geo.interpolate(a, b, fraction: s.progress(at: now))
        return Fix(coordinate: here, track: Geo.bearing(from: here, to: b), note: "posición estimada", live: false)
    }

    private func poll() async {
        while !Task.isCancelled {
            for f in flights {
                guard let hex = f.status.icao24 else { continue }
                let id = f.id
                if let p = await LivePositions.shared.position(icao24: hex) { positions[id] = p }
            }
            try? await Task.sleep(for: .seconds(10))
        }
    }
}

private extension Coordinate {
    var cl: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}
