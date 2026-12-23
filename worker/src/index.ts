import { activityPayload, alertPayload, type FlightRow } from "./activity.ts";
import { push, type ApnsEnv } from "./apns.ts";
import { changes, inboundDelay, nextPoll, normalize, pick, type RawFlight, type State } from "./flight.ts";

export interface Env extends ApnsEnv { DB: D1Database; APP_SECRET: string; FLIGHT_API_KEY: string; PROVIDER: string; MONTHLY_UNITS: string }

const PROVIDERS: Record<string, { base: string; headers: (k: string) => Record<string, string> }> = {
  rapidapi: { base: "https://aerodatabox.p.rapidapi.com", headers: (k) => ({ "X-RapidAPI-Key": k, "X-RapidAPI-Host": "aerodatabox.p.rapidapi.com" }) },
  apimarket: { base: "https://prod.api.market/api/v1/aedbx/aerodatabox", headers: (k) => ({ "x-api-market-key": k }) },
};
const UNITS = 2; // las consultas de vuelo son de nivel 2
const MAX_FLIGHTS = 200;
const PATH = /^(number\/[A-Z0-9]{3,8}|reg\/[A-Z0-9-]{2,10})\/\d{4}-\d{2}-\d{2}$/i;

class HttpError extends Error { status: number; constructor(status: number, message: string) { super(message); this.status = status; } }

/** Única puerta a la API de pago: caché compartida entre la app y el cron, y tope mensual propio. */
export async function lookup(env: Env, path: string, maxAge: number, now: number): Promise<string> {
  const hit = await env.DB.prepare("SELECT body, fetched FROM cache WHERE path = ?").bind(path).first<{ body: string; fetched: number }>();
  if (hit && now - hit.fetched < maxAge) return hit.body;
  const month = new Date(now * 1000).toISOString().slice(0, 7), cap = Number(env.MONTHLY_UNITS) || 0;
  // La reserva y la comprobación van en una sola sentencia para que dos consultas simultáneas no superen el tope.
  const ok = await env.DB.prepare(
    "INSERT INTO usage (month, units) SELECT ?1, ?2 WHERE ?2 <= ?3 ON CONFLICT (month) DO UPDATE SET units = units + ?2 WHERE units + ?2 <= ?3 RETURNING units",
  ).bind(month, UNITS, cap).first();
  if (!ok) { if (hit) return hit.body; throw new HttpError(429, "Tope mensual alcanzado"); }
  const p = PROVIDERS[env.PROVIDER] ?? PROVIDERS.rapidapi;
  const r = await fetch(`${p.base}/flights/${path}?withAircraftImage=false&withLocation=true${path.startsWith("number/") ? "&dateLocalRole=Departure" : ""}`, { headers: p.headers(env.FLIGHT_API_KEY) });
  if (!r.ok) { if (hit) return hit.body; throw new HttpError(r.status === 429 ? 429 : 502, `AeroDataBox ${r.status}`); }
  const body = r.status === 204 ? "[]" : (await r.text()) || "[]";
  await env.DB.prepare("INSERT INTO cache (path, body, fetched) VALUES (?1, ?2, ?3) ON CONFLICT (path) DO UPDATE SET body = ?2, fetched = ?3").bind(path, body, now).run();
  return body;
}

const states = (body: string, now: number): State[] => (JSON.parse(body) as RawFlight[]).map((f) => normalize(f, now));

async function sameSecret(given: string, expected: string): Promise<boolean> {
  if (!expected) return false;
  const h = async (s: string) => new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
  const [a, b] = await Promise.all([h(given), h(expected)]);
  return a.reduce((acc, v, i) => acc | (v ^ b[i]), 0) === 0;
}

const isText = (v: unknown, re: RegExp): v is string => typeof v === "string" && re.test(v);

export async function handle(req: Request, env: Env, now = Date.now() / 1000): Promise<Response> {
  if (!(await sameSecret(req.headers.get("authorization")?.replace(/^Bearer /, "") ?? "", env.APP_SECRET))) return new Response("No autorizado", { status: 401 });
  const url = new URL(req.url), [, v, resource, id, sub] = url.pathname.split("/");
  if (v !== "v1") return new Response("No existe", { status: 404 });
  try {
    if (req.method === "GET" && resource === "flights") {
      const path = url.pathname.slice("/v1/flights/".length);
      if (!PATH.test(path)) throw new HttpError(400, "Consulta no válida");
      const maxAge = Math.min(86_400, Math.max(300, Number(req.headers.get("x-max-age")) || 300));
      return new Response(await lookup(env, path.toUpperCase().replace(/^(NUMBER|REG)/, (m) => m.toLowerCase()), maxAge, now), { headers: { "content-type": "application/json" } });
    }
    if (!isText(id, /^[0-9A-Fa-f-]{36}$/)) throw new HttpError(400, "Identificador no válido");
    if (req.method === "DELETE" && resource === "flights") {
      await env.DB.prepare("DELETE FROM flights WHERE id = ?").bind(id).run();
      return new Response(null, { status: 204 });
    }
    if (req.method !== "PUT") throw new HttpError(405, "Método no admitido");
    const b = (await req.json().catch(() => { throw new HttpError(400, "JSON no válido"); })) as Record<string, unknown>;
    const token = /^[0-9a-f]{32,400}$/i;
    if (resource === "devices") {
      await env.DB.prepare(
        "INSERT INTO devices (id, apns_token, start_token, sandbox) VALUES (?1, ?2, ?3, ?4) ON CONFLICT (id) DO UPDATE SET apns_token = COALESCE(?2, apns_token), start_token = COALESCE(?3, start_token), sandbox = ?4",
      ).bind(id, isText(b.apnsToken, token) ? b.apnsToken : null, isText(b.startToken, token) ? b.startToken : null, b.sandbox ? 1 : 0).run();
    } else if (resource === "flights" && sub === "activity") {
      if (!isText(b.token, token)) throw new HttpError(400, "Token no válido");
      await env.DB.prepare("UPDATE flights SET activity_token = ?2, activity_started = CASE WHEN activity_token IS ?2 THEN activity_started ELSE ?3 END WHERE id = ?1").bind(id, b.token, now).run();
    } else if (resource === "flights") {
      const text = /^.{1,80}$/;
      if (!isText(b.deviceId, /^[0-9A-Fa-f-]{36}$/) || !isText(b.number, /^[A-Z0-9]{3,8}$/) || !isText(b.date, /^\d{4}-\d{2}-\d{2}$/) || !isText(b.from, /^[A-Z0-9]{3,4}$/) ||
        !isText(b.to, /^[A-Z0-9]{3,4}$/) || !isText(b.toCity, text) || !isText(b.fromZone, text) || !isText(b.toZone, text) || typeof b.departure !== "number" || typeof b.arrival !== "number")
        throw new HttpError(400, "Vuelo no válido");
      const n = await env.DB.prepare("SELECT COUNT(*) AS n FROM flights WHERE id <> ?").bind(id).first<{ n: number }>();
      if ((n?.n ?? 0) >= MAX_FLIGHTS) throw new HttpError(409, "Demasiados vuelos");
      const first = now + Math.max(0, b.departure - 48 * 3600 - now);
      // Al repetirse no se toca next_poll: abrir la app no adelanta las consultas del cron.
      await env.DB.prepare(
        `INSERT INTO flights (id, device_id, number, date, origin, destination, to_city, from_zone, to_zone, departure, arrival, next_poll) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)
         ON CONFLICT (id) DO UPDATE SET device_id=?2, number=?3, date=?4, origin=?5, destination=?6, to_city=?7, from_zone=?8, to_zone=?9, departure=?10, arrival=?11`,
      ).bind(id, b.deviceId, b.number, b.date, b.from, b.to, b.toCity, b.fromZone, b.toZone, b.departure, b.arrival, first).run();
    } else throw new HttpError(404, "No existe");
    return new Response(null, { status: 204 });
  } catch (e) {
    if (e instanceof HttpError) return new Response(e.message, { status: e.status });
    console.error(e);
    return new Response("Error interno", { status: 500 });
  }
}

export async function tick(env: Env, now = Date.now() / 1000): Promise<void> {
  const due = await env.DB.prepare("SELECT * FROM flights WHERE next_poll <= ? ORDER BY departure LIMIT 15").bind(now).all<FlightRow>();
  for (const f of due.results) {
    try { await process(env, f, now); } catch (e) {
      console.error(f.number, e);
      await env.DB.prepare("UPDATE flights SET next_poll = ? WHERE id = ?").bind(now + 1800, f.id).run();
    }
  }
  await env.DB.prepare("DELETE FROM cache WHERE fetched < ?").bind(now - 3 * 86_400).run();
}

async function process(env: Env, f: FlightRow, now: number): Promise<void> {
  const old = f.state ? (JSON.parse(f.state) as State) : null;
  const s = pick(states(await lookup(env, `number/${f.number}/${f.date}`, 240, now), now), f.origin, f.destination);
  const dep = s?.departure.best ?? f.departure, arr = s?.arrival.best ?? f.arrival;
  const wait = nextPoll(now, dep, arr, s?.phase ?? "scheduled", !!s?.arrival.belt);
  const device = await env.DB.prepare("SELECT * FROM devices WHERE id = ?").bind(f.device_id).first<{ apns_token: string | null; start_token: string | null; sandbox: number }>();
  let { activity_token: activity, activity_started: started, inbound_warned: warned } = f;

  if (s && device) {
    const sandbox = !!device.sandbox, news = changes(old, s, f.from_zone, f.to_zone);

    if (!warned && s.reg && !["enRoute", "landed", "cancelled", "diverted"].includes(s.phase) && dep - now < 4 * 3600 && dep > now) {
      const late = inboundDelay(states(await lookup(env, `reg/${s.reg.toUpperCase()}/${f.date}`, 2400, now).catch(() => "[]"), now), s);
      if (late) { news.push(`Tu avión llega tarde desde ${late.from}: posible retraso de unos ${late.minutes} min.`); warned = 1; }
    }
    if (news.length && device.apns_token) await push(env, now, device.apns_token, sandbox, "alert", alertPayload(f, news.join(" ")));

    const over = wait === null;
    // iOS corta una Live Activity a las 8 h: en vuelos largos se releva por una nueva antes de que ocurra.
    const expiring = !!activity && !over && now - (started ?? now) > 7.4 * 3600;
    if (activity && (over || expiring)) {
      const payload = activityPayload("end", f, s, now);
      if (expiring) (payload.aps as Record<string, unknown>)["dismissal-date"] = Math.floor(now);
      await push(env, now, activity, sandbox, "liveactivity", payload);
      activity = null; started = null;
    } else if (activity) {
      const r = await push(env, now, activity, sandbox, "liveactivity", activityPayload("update", f, s, now), news.length > 0);
      if (r === "gone") activity = null; // El usuario la cerró: no se reabre.
    }
    // `started` marca también un inicio pendiente de que la app mande su token, para no lanzar dos.
    if (!activity && !started && !over && device.start_token && dep - now < 3 * 3600 && s.phase !== "landed") {
      if ((await push(env, now, device.start_token, sandbox, "liveactivity", activityPayload("start", f, s, now, news[0]))) === "ok") started = now;
    }
  }

  // Terminado: se borra. Los datos de un vuelo pasado no tienen por qué seguir en el servidor.
  if (wait === null) { await env.DB.prepare("DELETE FROM flights WHERE id = ?").bind(f.id).run(); return; }
  await env.DB.prepare("UPDATE flights SET state = ?, next_poll = ?, departure = ?, arrival = ?, activity_token = ?, activity_started = ?, inbound_warned = ? WHERE id = ?")
    .bind(s ? JSON.stringify(s) : f.state, now + wait, dep, arr, activity, started, warned, f.id).run();
}

export default {
  fetch: (req, env) => handle(req, env),
  scheduled: (_e, env, ctx) => ctx.waitUntil(tick(env)),
} satisfies ExportedHandler<Env>;
