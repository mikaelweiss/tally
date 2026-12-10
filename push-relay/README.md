# Push relay

A Cloudflare Worker that sends long-timer reminders to iPhones for Tally servers. Apple only accepts pushes for an app from its own team's key, so self-hosted servers send theirs here. It passes the reminder to Apple and keeps nothing.

Servers use it unless they run with `--push-relay-url=""`.

## Set the key

Create a Production APNs key for `org.weisssolutions.tally` at <https://developer.apple.com/account/resources/authkeys/list>. Then, in this folder:

```bash
wrangler secret put APNS_KEY < ~/Downloads/AuthKey_<key ID>.p8
wrangler secret put APNS_KEY_ID
```

## Test and deploy

```bash
npm test
wrangler deploy
```
