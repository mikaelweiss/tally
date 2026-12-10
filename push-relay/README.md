# Push relay

A Cloudflare Worker that sends long-timer reminders to iPhones for Tally servers. Apple only accepts pushes for an app from its own team's key, so self-hosted servers send theirs here. It passes the reminder to Apple and keeps nothing.

Servers use it unless they run with `--push-relay-url=""`.

## Set the key

The relay uses the "Tally Relay Production" key (`Y69C5LSWNY`), which only works for Tally. Download it at <https://developer.apple.com/account/resources/authkeys/list>. Apple allows one download, so keep a private copy. Then, in this folder:

```bash
wrangler secret put APNS_KEY < ~/Downloads/AuthKey_Y69C5LSWNY.p8
```

## Test and deploy

```bash
npm test
wrangler deploy
```
