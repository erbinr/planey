export interface ApnsEnv { APNS_TOPIC: string; APNS_KEY_ID: string; APNS_TEAM_ID: string; APNS_PRIVATE_KEY?: string }

const b64url = (d: ArrayBuffer | Uint8Array | string) =>
  btoa(typeof d === "string" ? d : String.fromCharCode(...new Uint8Array(d))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

let cached: { jwt: string; at: number; kid: string } | null = null;

/** JWT ES256. Apple rechaza renovarlo más de una vez cada 20 min y caduca a la hora. */
export async function apnsToken(env: ApnsEnv, now: number): Promise<string> {
  if (cached && cached.kid === env.APNS_KEY_ID && now - cached.at < 2400) return cached.jwt;
  const pem = env.APNS_PRIVATE_KEY!.replace(/-----[^-]+-----|\s|\\n/g, "");
  const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const head = `${b64url(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID }))}.${b64url(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: Math.floor(now) }))}`;
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(head));
  cached = { jwt: `${head}.${b64url(sig)}`, at: now, kid: env.APNS_KEY_ID };
  return cached.jwt;
}

export type PushResult = "ok" | "gone" | "failed" | "disabled";

export async function push(env: ApnsEnv, now: number, token: string, sandbox: boolean, kind: "alert" | "liveactivity", payload: unknown, urgent = true): Promise<PushResult> {
  if (!env.APNS_PRIVATE_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM_ID) return "disabled";
  const r = await fetch(`https://${sandbox ? "api.sandbox" : "api"}.push.apple.com/3/device/${token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${await apnsToken(env, now)}`,
      "apns-topic": kind === "alert" ? env.APNS_TOPIC : `${env.APNS_TOPIC}.push-type.liveactivity`,
      "apns-push-type": kind, "apns-priority": urgent ? "10" : "5", "apns-expiration": String(Math.floor(now) + 3600),
    },
    body: JSON.stringify(payload),
  });
  if (r.ok) return "ok";
  const reason = await r.text();
  console.error("APNs", r.status, reason);
  return r.status === 410 || reason.includes("BadDeviceToken") ? "gone" : "failed";
}
