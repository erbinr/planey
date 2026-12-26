// Misma normalización que PlaneyCore (Providers.swift y TripLogic.swift). Tiempos en segundos Unix.
export type Phase = "scheduled" | "checkIn" | "boarding" | "gateClosed" | "enRoute" | "landed" | "cancelled" | "diverted";
export interface Side { airport: string; scheduled?: number; best?: number; terminal?: string; gate?: string; belt?: string }
export interface State { phase: Phase; departure: Side; arrival: Side; reg?: string; model?: string }

interface RawTime { utc: string }
interface RawSide {
  airport?: { iata?: string; icao?: string }; scheduledTime?: RawTime; revisedTime?: RawTime; predictedTime?: RawTime; runwayTime?: RawTime;
  terminal?: string; gate?: string; baggageBelt?: string;
}
export interface RawFlight { status?: string; departure: RawSide; arrival: RawSide; aircraft?: { reg?: string; model?: string } }

export function parseTime(t?: RawTime): number | undefined {
  if (!t?.utc) return undefined;
  const iso = t.utc.trim().replace(" ", "T");
  const ms = Date.parse(/(Z|[+-]\d\d:?\d\d)$/.test(iso) ? iso : iso + "Z");
  return Number.isNaN(ms) ? undefined : ms / 1000;
}

function side(s: RawSide): Side {
  const scheduled = parseTime(s.scheduledTime);
  return {
    airport: s.airport?.iata ?? s.airport?.icao ?? "", scheduled,
    best: parseTime(s.runwayTime ?? s.revisedTime ?? s.predictedTime) ?? scheduled,
    terminal: s.terminal || undefined, gate: s.gate || undefined, belt: s.baggageBelt || undefined,
  };
}

function phase(f: RawFlight, now: number): Phase {
  switch (f.status) {
    case "Canceled": case "CanceledUncertain": return "cancelled";
    case "Diverted": return "diverted";
    case "Arrived": return "landed";
    case "Departed": case "EnRoute": case "Approaching": return "enRoute";
    case "CheckIn": return "checkIn";
    case "Boarding": return "boarding";
    case "GateClosed": return "gateClosed";
  }
  const landed = parseTime(f.arrival.runwayTime), left = parseTime(f.departure.runwayTime);
  return landed && landed <= now ? "landed" : left && left <= now ? "enRoute" : "scheduled";
}

export const normalize = (f: RawFlight, now: number): State =>
  ({ phase: phase(f, now), departure: side(f.departure), arrival: side(f.arrival), reg: f.aircraft?.reg, model: f.aircraft?.model });

export function pick(list: State[], from: string, to: string): State | undefined {
  return list.find((s) => s.departure.airport === from && s.arrival.airport === to) ?? list.find((s) => s.departure.airport === from);
}

export const delay = (s: Side): number => (s.best && s.scheduled ? Math.round((s.best - s.scheduled) / 60) : 0);
export const airborne = (p: Phase): boolean => p === "enRoute" || p === "diverted";

const H = 3600;
/** Segundos hasta la siguiente consulta, o null si ya no hace falta. Solo se vigila desde 48 h antes. */
export function nextPoll(now: number, departure: number, arrival: number, p: Phase, hasBelt: boolean): number | null {
  if (p === "cancelled") return null;
  if (p === "landed") return hasBelt || now > arrival + H ? null : 15 * 60;
  if (now > arrival + 12 * H) return null;
  const left = departure - now;
  if (left > 48 * H) return left - 48 * H;
  if (left > 24 * H) return 12 * H;
  if (left > 6 * H) return 4 * H;
  if (left > 3 * H) return H;
  if (airborne(p)) return arrival - now > H ? H : 20 * 60;
  return 20 * 60;
}

const clock = (t: number, zone: string) => new Intl.DateTimeFormat("es-ES", { hour: "2-digit", minute: "2-digit", timeZone: zone }).format(t * 1000);

/** Cambios que merecen un aviso, del más urgente al menos. */
export function changes(old: State | null, s: State, fromZone: string, toZone: string): string[] {
  const out: string[] = [];
  if (s.phase === "cancelled") return old?.phase === "cancelled" ? [] : ["El vuelo aparece como cancelado. Contacta con la aerolínea."];
  if (s.phase === "diverted" && old?.phase !== "diverted") out.push("El vuelo se ha desviado a otro aeropuerto.");
  if (s.phase === "landed") {
    if (s.arrival.belt && s.arrival.belt !== old?.arrival.belt) out.push(`Maletas en la cinta ${s.arrival.belt}.`);
    else if (old && old.phase !== "landed") out.push("Has aterrizado.");
    return out;
  }
  if (airborne(s.phase)) {
    if (Math.abs(delay(s.arrival) - (old ? delay(old.arrival) : 0)) >= 15 && s.arrival.best) out.push(`Nueva hora de llegada: ${clock(s.arrival.best, toZone)}.`);
    return out;
  }
  if (s.phase === "boarding" && old && old.phase !== "boarding") out.push(`Embarcando${s.departure.gate ? ` por la puerta ${s.departure.gate}` : ""}.`);
  if (s.departure.gate && s.departure.gate !== old?.departure.gate) out.push(old?.departure.gate ? `Cambio de puerta: ${old.departure.gate} → ${s.departure.gate}.` : `Puerta ${s.departure.gate}.`);
  if (old?.departure.terminal && s.departure.terminal && s.departure.terminal !== old.departure.terminal) out.push(`Cambio de terminal: ahora es la ${s.departure.terminal}.`);
  if (Math.abs(delay(s.departure) - (old ? delay(old.departure) : 0)) >= 10 && s.departure.best) out.push(`Nueva hora de salida: ${clock(s.departure.best, fromZone)}.`);
  return out;
}

/** Minutos de retraso que impone el avión entrante, si es bastante peor de lo anunciado. */
export function inboundDelay(rotation: State[], mine: State): { from: string; minutes: number } | null {
  const sched = mine.departure.scheduled;
  if (!sched) return null;
  const inbound = rotation
    .filter((r) => r.arrival.airport === mine.departure.airport && r.phase !== "cancelled" && r.departure.scheduled! < sched && (r.arrival.scheduled ?? 0) <= sched + 1800)
    .sort((a, b) => b.departure.scheduled! - a.departure.scheduled!)[0];
  if (!inbound?.arrival.best) return null;
  const m = (mine.model ?? inbound.model ?? "").toUpperCase();
  const turnaround = /A330|A340|A350|A380|747|767|777|787/.test(m) ? 75 : /ATR|CRJ|DASH|DHC|EMBRAER 1|ERJ/.test(m) ? 25 : 35;
  const earliest = inbound.arrival.best + turnaround * 60;
  return earliest - (mine.departure.best ?? sched) > 600 ? { from: inbound.departure.airport, minutes: Math.round((earliest - sched) / 60) } : null;
}
