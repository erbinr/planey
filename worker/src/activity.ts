import { delay, type State } from "./flight.ts";

export interface FlightRow {
  id: string; device_id: string; number: string; date: string; origin: string; destination: string; to_city: string; from_zone: string; to_zone: string;
  departure: number; arrival: number; state: string | null; next_poll: number; activity_token: string | null; activity_started: number | null; inbound_warned: number;
}

/** Debe coincidir campo a campo con FlightActivityAttributes.ContentState (Shared/FlightActivityAttributes.swift). */
export const contentState = (f: FlightRow, s: State) => ({
  phase: s.phase, departure: s.departure.best ?? f.departure, arrival: s.arrival.best ?? f.arrival,
  departureDelay: delay(s.departure), arrivalDelay: delay(s.arrival),
  gate: s.departure.gate, terminal: s.departure.terminal, arrivalTerminal: s.arrival.terminal, belt: s.arrival.belt,
});

const spaced = (n: string) => `${n.slice(0, 2)} ${n.slice(2)}`;

export function activityPayload(event: "start" | "update" | "end", f: FlightRow, s: State, now: number, alert?: string) {
  return {
    aps: {
      timestamp: Math.floor(now), event, "content-state": contentState(f, s), "stale-date": Math.floor(now) + 2 * 3600,
      ...(event === "start" && {
        "attributes-type": "FlightActivityAttributes",
        attributes: { flightID: f.id, number: spaced(f.number), from: f.origin, to: f.destination, toCity: f.to_city, fromZone: f.from_zone, toZone: f.to_zone },
        // Apple exige un aviso para iniciar una actividad por push.
        alert: { title: `${spaced(f.number)} a ${f.to_city}`, body: alert ?? "Seguimiento en directo." },
      }),
      ...(event === "end" && { "dismissal-date": Math.floor(now) + 3600 }),
    },
  };
}

export const alertPayload = (f: FlightRow, body: string) => ({
  aps: { alert: { title: `${spaced(f.number)} · ${f.origin} → ${f.destination}`, body }, sound: "default", "thread-id": f.id },
});
