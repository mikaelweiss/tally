// Stateless Cloudflare Worker APNs push relay for self-hosted Tally servers.
// Stores zero user data; signs short-lived ES256 APNs JWTs and forwards forgotten-timer alerts.

function base64url(bytes) {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function pemToArrayBuffer(pem) {
  const b64 = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return bytes.buffer;
}

async function signAPNsJWT(keyPem, keyID, teamID) {
  const enc = new TextEncoder();
  const header = base64url(enc.encode(JSON.stringify({ alg: "ES256", kid: keyID })));
  const claims = base64url(enc.encode(JSON.stringify({ iss: teamID, iat: Math.floor(Date.now() / 1000) })));
  const input = `${header}.${claims}`;

  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(keyPem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );
  const sig = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    cryptoKey,
    enc.encode(input)
  );
  return `${input}.${base64url(new Uint8Array(sig))}`;
}

function formatDuration(minutes) {
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  if (h > 0 && m > 0) return `${h}h ${m}m`;
  if (h > 0) return `${h} hour${h === 1 ? "" : "s"}`;
  return `${m} min`;
}

export default {
  async fetch(request, env) {
    if (request.method === "GET" && new URL(request.url).pathname === "/health") {
      return Response.json({ ok: true });
    }
    if (request.method !== "POST") {
      return new Response("Method Not Allowed", { status: 405 });
    }
    if (env.RELAY_SECRET) {
      const auth = request.headers.get("Authorization") || "";
      if (auth !== `Bearer ${env.RELAY_SECRET}`) {
        return Response.json({ error: "unauthorized" }, { status: 401 });
      }
    }

    let body;
    try {
      body = await request.json();
    } catch {
      return Response.json({ error: "invalid_json" }, { status: 400 });
    }

    const { device_token, workspace_id, segment_id, project_name, task_name, elapsed_minutes } = body || {};
    if (!device_token || !/^[a-fA-F0-9]{64,200}$/.test(device_token)) {
      return Response.json({ error: "invalid_device_token" }, { status: 400 });
    }

    const jwt = await signAPNsJWT(env.APNS_KEY_P8, env.APNS_KEY_ID, env.APNS_TEAM_ID);
    const apnsHost = env.APNS_ENVIRONMENT === "sandbox"
      ? "https://api.sandbox.push.apple.com"
      : "https://api.push.apple.com";

    const apnsPayload = {
      aps: {
        alert: {
          title: `Timer running for ${formatDuration(Number(elapsed_minutes) || 240)}`,
          body: `${project_name || "Project"} · ${task_name || "Task"} is still running.`,
        },
        sound: "default",
        category: "FORGOTTEN_TIMER",
      },
      workspace_id: workspace_id || "",
      segment_id: segment_id || "",
    };

    const res = await fetch(`${apnsHost}/3/device/${device_token}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${jwt}`,
        "apns-topic": env.APNS_BUNDLE_ID || "org.weisssolutions.tally",
        "apns-push-type": "alert",
        "apns-priority": "10",
        "content-type": "application/json",
      },
      body: JSON.stringify(apnsPayload),
    });

    if (!res.ok) {
      const detail = await res.text();
      return Response.json({ ok: false, apns_status: res.status, detail }, { status: 502 });
    }
    return Response.json({ ok: true });
  },
};
