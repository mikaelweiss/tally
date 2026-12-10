import { test } from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync, createPublicKey, verify } from "node:crypto";
import worker, { check, importKey, signJwt } from "./index.js";

const bundleID = "org.weisssolutions.tally";
const ok = () => ({
  token: "ab".repeat(32),
  headers: { "apns-topic": bundleID, "apns-push-type": "alert", "apns-priority": "10" },
  payload: { aps: { alert: { title: "Still working?" } } },
});

test("accepts a reminder", () => {
  assert.equal(check(ok(), bundleID), null);
});

test("refuses other apps, odd tokens, extra headers and huge payloads", () => {
  const cases = [
    [(m) => (m.headers["apns-topic"] = "com.example.other"), "RelayTopicNotAllowed"],
    [(m) => (m.token = "../../x"), "RelayBadToken"],
    [(m) => (m.headers.authorization = "bearer x"), "RelayBadHeaders"],
    [(m) => (m.headers["apns-push-type"] = "voip"), "RelayBadPushType"],
    [(m) => (m.payload = { x: "y".repeat(5000) }), "RelayPayloadTooLarge"],
  ];
  for (const [spoil, reason] of cases) {
    const m = ok();
    spoil(m);
    assert.equal(check(m, bundleID), reason);
  }
});

test("signs an ES256 provider token APNs can verify", async () => {
  const { privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const pem = privateKey.export({ type: "pkcs8", format: "pem" });
  const jwt = await signJwt(await importKey(pem), "KEYID12345", "976SMHMA6R", 1_700_000_000);
  const [h, c, s] = jwt.split(".");
  assert.deepEqual(JSON.parse(Buffer.from(h, "base64url")), { alg: "ES256", kid: "KEYID12345" });
  assert.deepEqual(JSON.parse(Buffer.from(c, "base64url")), { iss: "976SMHMA6R", iat: 1_700_000_000 });
  const good = verify("sha256", Buffer.from(`${h}.${c}`), { key: createPublicKey(privateKey), dsaEncoding: "ieee-p1363" }, Buffer.from(s, "base64url"));
  assert.ok(good);
});

test("payload must be a JSON object", () => {
  for (const payload of [undefined, null, "x", [1]]) {
    const m = ok();
    m.payload = payload;
    assert.equal(check(m, bundleID), "RelayBadPayload");
  }
});

const env = (over = {}) => ({
  BUNDLE_ID: bundleID,
  LIMITER: { limit: async () => ({ success: true }) },
  DEVICE_LIMITER: { limit: async () => ({ success: true }) },
  ...over,
});
const post = (body) => new Request("https://relay/v1/push", { method: "POST", body });

test("refuses oversized bodies before parsing", async () => {
  const resp = await worker.fetch(post("x".repeat(9000)), env());
  assert.equal(resp.status, 413);
});

test("limits pushes per device token", async () => {
  const seen = [];
  const resp = await worker.fetch(post(JSON.stringify(ok())), env({ DEVICE_LIMITER: { limit: async (k) => (seen.push(k), { success: false }) } }));
  assert.equal(resp.status, 429);
  assert.deepEqual(seen, [{ key: "ab".repeat(32) }]);
});

test("unknown routes and methods are 404", async () => {
  assert.equal((await worker.fetch(new Request("https://relay/v1/push"), env())).status, 404);
  assert.equal((await worker.fetch(new Request("https://relay/other", { method: "POST" }), env())).status, 404);
});
