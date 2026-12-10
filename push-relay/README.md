# Tally APNs Push Relay

Stateless Cloudflare Worker that forwards forgotten-timer alerts from self-hosted Tally servers to Apple APNs without storing any user or workspace data.

## Required Secrets (`wrangler secret put`)
- `APNS_KEY_P8` — Apple APNs `.p8` private key contents
- `APNS_KEY_ID` — 10-character APNs Key ID
- `APNS_TEAM_ID` — Apple Developer Team ID
- `RELAY_SECRET` (optional) — Shared bearer secret if restricting relay access

## Deploy
```bash
wrangler deploy
```
