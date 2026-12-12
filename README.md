# Tally

Open-source native macOS and iOS time tracker inspired by classic Harvest — built on SQLite, offline-first sync, teams, timesheet approvals, and native PDF invoicing.

- **Website:** [tally.weisssolutions.org](https://tally.weisssolutions.org)
- **License:** MIT

## Workspace Modes

1. **This Mac (Solo):** Direct local SQLite database with zero background server. Migrate to any server later in one click.
2. **Self-Hosted (Teams or Solo):** Single static Go + SQLite binary installed over SSH from the macOS app. Zero SMTP required — invite teammates and pair iOS devices using one-time invite links and QR codes.
3. **Hosted Cloud (Free):** Multi-workspace sync at `tally.weisssolutions.org` with email sign-in, teams, and forgotten-timer push notifications.

## Repository Layout

- `server/` — Go + SQLite (`modernc.org/sqlite`) API, `sync_seq` sync engine, SSE wake-up stream, auth, approvals, invoicing, and embedded download page.
- `apple/project.yml`: One Xcode project for the Mac app, iPhone app, and widget. Run `xcodegen` in `apple/`, then open `Tally.xcodeproj`.
- `apple/Packages/TallyCore/` — Shared Swift package (GRDB SQLite schema, offline outbox & sync engine, rate/cost/rounding/invoice/idle domain logic).
- `apple/macOS/` — Native SwiftUI + AppKit menu bar app, Timbre-style standalone main window, idle detection, PDF/Mail invoicing, SSH self-host installer, and two builds: the DMG with Sparkle updates and the sandboxed Mac App Store build.
- `apple/iOS/` — Native SwiftUI companion app, WidgetKit Home Screen widget, and actionable forgotten-timer notifications.
- `push-relay/` — Stateless Cloudflare Worker APNs relay for self-hosted servers.
- `changelogs/` — Unified per-channel release notes compiled by `scripts/release.sh`.
