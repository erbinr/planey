import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { beforeEach, test } from "node:test";
import { changes, nextPoll, normalize, type State } from "../src/flight.ts";
import { handle, tick, type Env } from "../src/index.ts";

// D1 es SQLite: un adaptador mínimo permite probar las consultas reales.
function d1(): D1Database {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(`${import.meta.dirname}/../migrations/0001_init.sql`, "utf8"));
  const prepare = (sql: string) => {
    let args: any[] = [];
    const st = db.prepare(sql);
    // SQLite numera ?1, ?2…; node:sqlite acepta los valores por posición.
    return { bind(...a: any[]) { args = a; return this; }, first: async () => st.get(...args) ?? null, all: async () => ({ results: st.all(...args) }), run: async () => st.run(...args) };
  };
  return { prepare } as unknown as D1Database;
}

const pem = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }) as string;
const DEP = Date.parse("2026-03-12T15:45:00Z") / 1000, ARR = Date.parse("2026-03-12T18:15:00Z") / 1000, H = 3600;
const DEVICE = "11111111-1111-4111-8111-111111111111", FLIGHT = "22222222-2222-4222-8222-222222222222";
const utc = (t: number) => ({ utc: new Date(t * 1000).toISOString().slice(0, 16).replace("T", " ") + "Z" });
const raw = (o: any = {}) => ({
  status: o.status ?? "Expected", aircraft: { reg: o.reg, model: "Airbus A320" },
  departure: { airport: { iata: "MAD" }, scheduledTime: utc(DEP), revisedTime: utc(DEP + (o.delay ?? 0) * 60), gate: o.gate, terminal: "4" },
  arrival: { airport: { iata: "LHR" }, scheduledTime: utc(ARR), revisedTime: utc(ARR + (o.delay ?? 0) * 60), baggageBelt: o.belt },
});

let env: Env, api: any[], rotation: any[], apiCalls: string[], pushes: { url: string; type: string; body: any }[], apns: () => Response;
beforeEach(() => {
  env = { DB: d1(), APP_SECRET: "s3cret", FLIGHT_API_KEY: "k", PROVIDER: "rapidapi", MONTHLY_UNITS: "400", APNS_TOPIC: "a.b", APNS_KEY_ID: "K", APNS_TEAM_ID: "T", APNS_PRIVATE_KEY: pem };
  api = [raw()]; rotation = []; apiCalls = []; pushes = []; apns = () => new Response("");
  globalThis.fetch = (async (url: string, init: any) => {
    if (url.includes("push.apple.com")) { pushes.push({ url, type: init.headers["apns-push-type"], body: JSON.parse(init.body) }); return apns(); }
    apiCalls.push(url);
    return Response.json(url.includes("/reg/") ? rotation : api);
  }) as any;
});

const call = (method: string, path: string, body?: unknown, now = DEP - 10 * H, secret = "s3cret") =>
  handle(new Request(`https://w${path}`, { method, headers: { authorization: `Bearer ${secret}`, "x-max-age": "300" }, body: body ? JSON.stringify(body) : undefined }), env, now);
const flight = { deviceId: DEVICE, number: "IB3166", date: "2026-03-12", from: "MAD", to: "LHR", toCity: "Londres", fromZone: "Europe/Madrid", toZone: "Europe/London", departure: DEP, arrival: ARR };
async function setup(now = DEP - 10 * H) {
  assert.equal((await call("PUT", `/v1/devices/${DEVICE}`, { apnsToken: "a".repeat(64), startToken: "b".repeat(64), sandbox: true }, now)).status, 204);
  assert.equal((await call("PUT", `/v1/flights/${FLIGHT}`, flight, now)).status, 204);
}
const alerts = () => pushes.filter((p) => p.type === "alert").map((p) => p.body.aps.alert.body);
const events = () => pushes.filter((p) => p.type === "liveactivity").map((p) => p.body.aps.event);

test("exige el secreto y valida las entradas", async () => {
  assert.equal((await call("GET", "/v1/flights/number/IB3166/2026-03-12", undefined, DEP, "mal")).status, 401);
  env.APP_SECRET = "";
  assert.equal((await call("GET", "/v1/flights/number/IB3166/2026-03-12", undefined, DEP, "")).status, 401);
  env.APP_SECRET = "s3cret";
  assert.equal((await call("GET", "/v1/flights/number/../../airports/2026-03-12")).status, 400);
  assert.equal((await call("PUT", `/v1/flights/${FLIGHT}`, { ...flight, number: "x" })).status, 400);
  assert.equal((await call("PUT", "/v1/flights/1", flight)).status, 400);
  assert.equal(apiCalls.length, 0);
});

test("la caché evita repetir consultas y el tope mensual se respeta", async () => {
  env.MONTHLY_UNITS = "4";
  const get = (n: string, now: number) => call("GET", `/v1/flights/number/${n}/2026-03-12`, undefined, now);
  await get("IB1", DEP); await get("ib1", DEP + 100);
  assert.equal(apiCalls.length, 1);
  await get("IB2", DEP);
  assert.equal((await get("IB3", DEP)).status, 429);
  assert.equal((await get("IB1", DEP + 9000)).status, 200, "sin cuota se sirve lo último conocido");
  assert.equal(apiCalls.length, 2);
  assert.equal((await get("IB3", DEP + 31 * 86400)).status, 200, "el mes siguiente se renueva");
});

test("avisa de puerta y retraso una sola vez", async () => {
  await setup();
  await tick(env, DEP - 10 * H);
  assert.deepEqual(alerts(), []);
  api = [raw({ gate: "S24", delay: 25 })];
  await tick(env, DEP - 9 * H);
  assert.equal(apiCalls.length, 1, "aún no tocaba consultar");
  await tick(env, DEP - 6 * H);
  await tick(env, DEP - 2 * H);
  assert.deepEqual(alerts(), ["Puerta S24. Nueva hora de salida: 17:10."]);
  api = [raw({ gate: "K90", delay: 25 })];
  await tick(env, DEP - 1.5 * H);
  assert.equal(alerts()[1], "Cambio de puerta: S24 → K90.");
});

test("ciclo completo de la Live Activity", async () => {
  await setup(DEP - 2 * H);
  await tick(env, DEP - 2 * H);
  assert.deepEqual(events(), ["start"]);
  assert.ok(pushes[0].url.startsWith("https://api.sandbox.push.apple.com/3/device/bbb"));
  assert.equal(pushes[0].body.aps.attributes.flightID, FLIGHT);
  await tick(env, DEP - 1.6 * H);
  assert.deepEqual(events(), ["start"], "sin token todavía, no se inicia otra");
  await call("PUT", `/v1/flights/${FLIGHT}/activity`, { token: "c".repeat(64) }, DEP - 1.6 * H);
  api = [raw({ status: "EnRoute" })];
  await tick(env, DEP + 0.5 * H);
  api = [raw({ status: "Arrived", belt: "7" })];
  await tick(env, ARR + 300);
  assert.deepEqual(events(), ["start", "update", "end"]);
  assert.equal(pushes.at(-1)!.body.aps["content-state"].belt, "7");
  assert.ok(alerts().includes("Maletas en la cinta 7."));
  assert.equal(await env.DB.prepare("SELECT * FROM flights").first(), null, "el vuelo terminado no se conserva");
});

test("releva la actividad antes de las 8 h y no la reabre si el usuario la cerró", async () => {
  await setup(DEP - 2 * H);
  api = [{ ...raw({ status: "EnRoute" }), arrival: { airport: { iata: "LHR" }, scheduledTime: utc(DEP + 12 * H) } }];
  await call("PUT", `/v1/flights/${FLIGHT}/activity`, { token: "c".repeat(64) }, DEP - 2 * H);
  await tick(env, DEP + 6 * H);
  assert.deepEqual(events(), ["end", "start"]);
  await call("PUT", `/v1/flights/${FLIGHT}/activity`, { token: "d".repeat(64) }, DEP + 6 * H);
  apns = () => new Response("Unregistered", { status: 410 });
  await tick(env, DEP + 7.5 * H);
  await tick(env, DEP + 9 * H);
  assert.deepEqual(events(), ["end", "start", "update"]);
});

test("avisa por el avión entrante antes que la aerolínea", async () => {
  await setup(DEP - 3 * H);
  api = [raw({ reg: "EC-MXV" })];
  rotation = [{ status: "EnRoute", departure: { airport: { iata: "BCN" }, scheduledTime: utc(DEP - 2.25 * H) }, arrival: { airport: { iata: "MAD" }, scheduledTime: utc(DEP - H), revisedTime: utc(DEP) } }];
  await tick(env, DEP - 2.9 * H);
  await tick(env, DEP - 2 * H);
  assert.deepEqual(alerts(), ["Tu avión llega tarde desde BCN: posible retraso de unos 35 min."]);
});

test("un vuelo de tres horas cabe en la cuota gratuita", () => {
  let now = DEP - 48 * H, n = 0;
  for (; ;) {
    n++;
    const w = nextPoll(now, DEP, ARR, now >= ARR ? "landed" : now >= DEP ? "enRoute" : "scheduled", false);
    if (w === null) break;
    now += w;
  }
  assert.ok(n <= 35, `${n} consultas`);
  assert.equal(nextPoll(DEP - 72 * H, DEP, ARR, "scheduled", false), 24 * H);
});

test("cancelación: un solo aviso", () => {
  const s: State = normalize(raw({ status: "Canceled" }) as any, DEP);
  assert.equal(changes(null, s, "UTC", "UTC").length, 1);
  assert.equal(changes(s, s, "UTC", "UTC").length, 0);
});
