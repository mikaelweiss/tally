const HOST = "api.push.apple.com";
const HEADERS = ["apns-topic", "apns-push-type", "apns-priority", "apns-expiration", "apns-collapse-id"];
const MAX_PAYLOAD = 4096;
const MAX_BODY = 8192;

const JWT_WINDOW = 30 * 60;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/") {
      return new Response("Tally push relay\n");
    }
    if (request.method !== "POST" || url.pathname !== "/v1/push") {
      return reply(404, "NotFound");
    }
    const ip = request.headers.get("cf-connecting-ip") ?? "unknown";
    if (!(await env.LIMITER.limit({ key: ip })).success) {
      return reply(429, "RelayRateLimited");
    }
    const body = await readCapped(request);
    if (body === null) return reply(413, "RelayBodyTooLarge");
    let msg;
    try {
      msg = JSON.parse(body);
    } catch {
      return reply(400, "RelayBadJson");
    }
    const problem = check(msg, env.BUNDLE_ID);
    if (problem) return reply(400, problem);
    if (!(await env.DEVICE_LIMITER.limit({ key: msg.token })).success) {
      return reply(429, "RelayDeviceRateLimited");
    }
    return send(msg, env);
  },
};

async function readCapped(request) {
  if (Number(request.headers.get("content-length") ?? 0) > MAX_BODY) return null;
  const reader = request.body?.getReader();
  if (!reader) return "";
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > MAX_BODY) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  return new TextDecoder().decode(await new Blob(chunks).arrayBuffer());
}

export function check(msg, bundleID) {
  if (!msg || typeof msg !== "object") return "RelayBadJson";
  if (typeof msg.token !== "string" || !/^[0-9a-f]{64,200}$/i.test(msg.token)) return "RelayBadToken";
  const h = msg.headers;
  if (!h || typeof h !== "object") return "RelayBadHeaders";
  for (const [k, v] of Object.entries(h)) {
    if (!HEADERS.includes(k) || typeof v !== "string") return "RelayBadHeaders";
  }
  if (h["apns-topic"] !== bundleID) return "RelayTopicNotAllowed";
  if (h["apns-push-type"] !== "alert") return "RelayBadPushType";
  if (!msg.payload || typeof msg.payload !== "object" || Array.isArray(msg.payload)) return "RelayBadPayload";
  if (new TextEncoder().encode(JSON.stringify(msg.payload)).length > MAX_PAYLOAD) return "RelayPayloadTooLarge";
  return null;
}

async function send(msg, env) {
  let resp;
  try {
    resp = await fetch(`https://${HOST}/3/device/${msg.token}`, {
      method: "POST",
      headers: { ...msg.headers, authorization: `bearer ${await providerToken(env)}` },
      body: JSON.stringify(msg.payload),
    });
  } catch (e) {
    console.error({ upstream: String(e) });
    return reply(502, "RelayUpstreamFailed");
  }
  const reason = resp.status === 200 ? "" : ((await resp.json().catch(() => ({}))).reason ?? "");
  if (reason === "ExpiredProviderToken") cached = null;
  if (resp.status !== 200) console.log({ status: resp.status, reason, topic: msg.headers["apns-topic"] });
  return reply(resp.status, reason);
}

function reply(status, reason) {
  return Response.json(reason ? { reason } : {}, { status });
}

let cached = null;

async function providerToken(env) {
  const iat = Math.floor(Date.now() / 1000 / JWT_WINDOW) * JWT_WINDOW;
  if (cached?.iat !== iat) {
    cached = { iat, jwt: await signJwt(await importKey(env.APNS_KEY), env.APNS_KEY_ID, env.TEAM_ID, iat) };
  }
  return cached.jwt;
}

export async function importKey(pem) {
  const der = Uint8Array.from(atob(pem.replace(/-----[^-]+-----|\s/g, "")), (c) => c.charCodeAt(0));
  return crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
}

export async function signJwt(key, keyId, teamId, iat) {
  const input = `${b64url(JSON.stringify({ alg: "ES256", kid: keyId }))}.${b64url(JSON.stringify({ iss: teamId, iat }))}`;
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(input));
  return `${input}.${b64url(sig)}`;
}

function b64url(data) {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : new Uint8Array(data);
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
