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
        case "enRoute": state.arrivalDelay >= 10 ? "En vuelo · llega con +\(state.arrivalDelay) min" : "En vuelo · a su hora"
        case "gateClosed": "Puerta cerrada"
        case "boarding": "Embarcando"
        default: state.departureDelay >= 10 ? "Retrasado +\(state.departureDelay) min" : "A su hora"
        }
    }
    var tone: Color {
        if state.phase == "cancelled" || state.phase == "diverted" { return Theme.bad }
        return (state.isAirborne ? state.arrivalDelay : state.departureDelay) >= 10 && state.phase != "landed" ? Theme.apricot : Theme.good
    }
    /// Lo que hay que buscar ahora mismo: la puerta antes de volar y la cinta al llegar.
    var keyFact: (label: String, value: String) {
        if state.isAirborne || state.phase == "landed" { return ("Cinta", state.belt ?? "—") }
        return ("Puerta", state.gate ?? "—")
    }
}

struct FlightLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightActivityAttributes.self) { ctx in
            LockScreenView(ctx: ctx).padding(16)
                .activityBackgroundTint(Theme.card).activitySystemActionForegroundColor(Theme.ink)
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
                            Text("\(ctx.keyFact.label) \(ctx.keyFact.value)").bold()
                        }.font(.footnote)
                    }
                }
            } compactLeading: {
                Label(ctx.state.isAirborne ? ctx.attributes.to : ctx.keyFact.value, systemImage: "airplane").foregroundStyle(ctx.tone)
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
                VStack(spacing: 0) {
                    Text(ctx.keyFact.label).font(.caption2).foregroundStyle(.secondary)
                    Text(ctx.keyFact.value).font(.figure(.title2, .bold))
                }
                Spacer()
                Endpoint(code: ctx.attributes.to, time: ctx.arrivalClock, alignment: .trailing)
            }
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
            Text(code).font(.figure(.title3))
            Text(time).font(.caption).monospacedDigit().foregroundStyle(.secondary)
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
                        Text(f.number).font(.caption).foregroundStyle(.secondary)
                        Text(f.toCity).font(.figure(.title3, .bold)).lineLimit(2).minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                        Text("\(f.departure.dayLabel(zone)) · \(f.departure.clock(zone))").font(.footnote.weight(.semibold))
                            .foregroundStyle(f.delay >= 10 ? Theme.apricot : Theme.ink)
                        Text(f.gate.map { "Puerta \($0)" } ?? "\(f.from) → \(f.to)").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "airplane.departure").font(.title2).foregroundStyle(Theme.petrol)
                        Text("Sin vuelos próximos").font(.caption).multilineTextAlignment(.center)
                    }
                }
            }
            .foregroundStyle(Theme.ink).containerBackground(Theme.paper, for: .widget)
        }
        .configurationDisplayName("Próximo vuelo").description("Destino, hora y puerta.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
