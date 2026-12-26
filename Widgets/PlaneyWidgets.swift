import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PlaneyWidgets: WidgetBundle {
    var body: some Widget {
        FlightLiveActivity()
        NextFlightWidget()
    }
}

private typealias Ctx = ActivityViewContext<FlightActivityAttributes>

private extension ActivityViewContext where Attributes == FlightActivityAttributes {
    var departureClock: String { state.departureDate.clock(TimeZone(identifier: attributes.fromZone) ?? .current) }
    var arrivalClock: String { state.arrivalDate.clock(TimeZone(identifier: attributes.toZone) ?? .current) }

    var headline: String {
        switch state.phase {
        case "cancelled": "Cancelado"
        case "diverted": "Desviado"
        case "landed": "Has llegado a \(attributes.toCity)"
        case "enRoute": state.arrivalDelay >= 10 ? "En vuelo, \(state.arrivalDelay) min tarde" : "En vuelo, a su hora"
        case "gateClosed": "Puerta cerrada"
        case "boarding": "Embarcando"
        default: state.departureDelay >= 10 ? "Sale \(state.departureDelay) min tarde" : "A su hora"
        }
    }
    var tone: Color {
        if state.phase == "cancelled" || state.phase == "diverted" { return Theme.bad }
        return (state.isAirborne ? state.arrivalDelay : state.departureDelay) >= 10 && state.phase != "landed" ? Theme.late : Theme.good
    }
    /// Lo que hay que buscar ahora mismo: la puerta antes de volar y la cinta al llegar.
    var keyFact: (label: String, value: String)? {
        if state.isAirborne || state.phase == "landed" { return state.belt.map { ("Cinta", $0) } }
        return state.gate.map { ("Puerta", $0) }
    }
}

struct FlightLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightActivityAttributes.self) { ctx in
            LockScreenView(ctx: ctx).padding(16)
                .activityBackgroundTint(Theme.raised).activitySystemActionForegroundColor(Theme.ink)
                .widgetURL(URL(string: "planey://flight/\(ctx.attributes.flightID)"))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Endpoint(code: ctx.attributes.from, time: ctx.departureClock, alignment: .leading) }
                DynamicIslandExpandedRegion(.trailing) { Endpoint(code: ctx.attributes.to, time: ctx.arrivalClock, alignment: .trailing) }
                DynamicIslandExpandedRegion(.center) { Text(ctx.attributes.number).font(.caption).foregroundStyle(.secondary) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        FlightProgress(ctx: ctx)
                        HStack {
                            Text(ctx.headline).foregroundStyle(ctx.tone)
                            Spacer()
                            if let k = ctx.keyFact { Text("\(k.label) \(k.value)").bold() }
                        }.font(.footnote)
                    }
                }
            } compactLeading: {
                Label(ctx.state.isAirborne ? ctx.attributes.to : ctx.keyFact?.value ?? ctx.attributes.to, systemImage: "airplane").foregroundStyle(ctx.tone)
            } compactTrailing: {
                Countdown(ctx: ctx).frame(maxWidth: 56)
            } minimal: {
                Image(systemName: "airplane").foregroundStyle(ctx.tone)
            }
        }
    }
}

private struct LockScreenView: View {
    let ctx: Ctx
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(ctx.headline).font(.subheadline.weight(.semibold)).foregroundStyle(ctx.tone)
                Spacer()
                Text(ctx.attributes.number).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .center) {
                Endpoint(code: ctx.attributes.from, time: ctx.departureClock, alignment: .leading)
                Spacer()
                if let k = ctx.keyFact { Sign(label: k.label, value: k.value) }
                Spacer()
                Endpoint(code: ctx.attributes.to, time: ctx.arrivalClock, alignment: .trailing)
            }
            SkyStrip(from: ctx.attributes.from, to: ctx.attributes.to, departure: ctx.state.departureDate, arrival: ctx.state.arrivalDate).frame(height: 8)
            FlightProgress(ctx: ctx)
            if ctx.isStale { Text("Sin novedades recientes; abre Planey para actualizar").font(.caption2).foregroundStyle(.secondary) }
        }
        .foregroundStyle(Theme.ink)
    }
}

private struct Endpoint: View {
    let code: String, time: String, alignment: HorizontalAlignment
    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(code).font(.cockpit(22))
            Text(time).font(.cockpit(14, bold: false)).foregroundStyle(.secondary)
        }
    }
}

/// La barra avanza sola con los horarios, sin gastar actualizaciones push.
private struct FlightProgress: View {
    let ctx: Ctx
    var body: some View {
        if ctx.state.isAirborne {
            ProgressView(timerInterval: ctx.state.departureDate...ctx.state.arrivalDate, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .tint(ctx.tone)
        } else {
            HStack(spacing: 4) {
                ProgressView(value: ctx.state.phase == "landed" ? 1 : 0).tint(ctx.tone)
                if !["landed", "cancelled"].contains(ctx.state.phase) { Countdown(ctx: ctx).font(.caption).frame(maxWidth: 64) }
            }
        }
    }
}

private struct Countdown: View {
    let ctx: Ctx
    var body: some View {
        if ["landed", "cancelled"].contains(ctx.state.phase) {
            Image(systemName: ctx.state.phase == "landed" ? "checkmark" : "xmark")
        } else {
            let target = ctx.state.isAirborne ? ctx.state.arrivalDate : ctx.state.departureDate
            Text(timerInterval: Date.now...max(target, .now.addingTimeInterval(1)), countsDown: true)
                .monospacedDigit().multilineTextAlignment(.trailing)
        }
    }
}

struct NextFlightEntry: TimelineEntry {
    let date: Date
    let flight: NextFlightSummary?
}

struct NextFlightProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextFlightEntry { .init(date: .now, flight: nil) }
    func getSnapshot(in context: Context, completion: @escaping (NextFlightEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NextFlightEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(3600))))
    }
    private func entry() -> NextFlightEntry {
        let f = NextFlightSummary.load()
        return .init(date: .now, flight: f.flatMap { $0.arrival > .now ? $0 : nil })
    }
}

struct NextFlightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextFlight", provider: NextFlightProvider()) { entry in
            Group {
                if let f = entry.flight {
                    let zone = TimeZone(identifier: f.fromZone) ?? .current
                    VStack(alignment: .leading, spacing: 4) {
                        SkyStrip(from: f.from, to: f.to, departure: f.departure, arrival: f.arrival).frame(height: 34).padding(.horizontal, -16).padding(.top, -16)
                        Spacer(minLength: 0)
                        Text(f.toCity).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        Text(f.departure.clock(zone)).font(.cockpit(24)).foregroundStyle(f.delay >= 10 ? Theme.late : Theme.ink)
                        if let g = f.gate { Sign(label: "Puerta", value: g, size: 15) } else { Text(f.departure.dayLabel(zone)).font(.caption).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "airplane.departure").font(.title2).foregroundStyle(Theme.action)
                        Text("Sin vuelos próximos").font(.caption).multilineTextAlignment(.center)
                    }
                }
            }
            .foregroundStyle(Theme.ink).containerBackground(Theme.raised, for: .widget)
        }
        .configurationDisplayName("Próximo vuelo").description("Destino, hora y puerta.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
