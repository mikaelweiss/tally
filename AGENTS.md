# Tally Engineering & Product Standards

## Identity & Distribution
- **App Name:** Tally
- **Bundle ID:** `org.weisssolutions.tally` (widget: `org.weisssolutions.tally.widget`)
- **Website:** `https://tally.weisssolutions.org`
- **License:** MIT (Hosted Cloud is 100% free — no Stripe, billing, or paywalls)
- **Distribution:** The Mac app ships two ways from one codebase: a Developer ID–signed, notarized DMG + Sparkle EdDSA `appcast.xml` via GitHub Releases (`Tally` target), and a sandboxed Mac App Store build (`TallyAppStore` target, `MAC_APP_STORE` flag, no Sparkle, uploaded with `scripts/testflight-macos.sh`) on the same App Store listing as iOS. iOS ships via the App Store and TestFlight (`scripts/testflight-ios.sh`).
- **Mac App Store sandbox:** Code the sandbox blocks (reading `~/.ssh`, Sparkle) stays behind `MAC_APP_STORE`. The App Store build reads only the SSH key the person picks, and its bundled servers ship gzip-compressed.

## Commands
- Server: `go test -race ./...` in `server/`.
- Shared Swift core: `swift test` in `apple/Packages/TallyCore`.
- Xcode project is generated: run `xcodegen` in `apple/` after editing `apple/project.yml`.
- Release: `scripts/release.sh <macos|ios|server> <version>` (from a clean `main`); macOS release builds run in `.github/workflows/release-macos.yml` on the pushed tag.

## Architecture Invariants
- **Single-cursor sync (`sync_seq`):** Every workspace on the server increments one monotonic `sync_seq` inside the same SQLite write transaction as every mutation. Deletes are soft deletes (`deleted_at` + bumped `sync_seq`).
- **One sync pull path:** Cold launch, wake from sleep, reconnect, manual refresh, and SSE (`{"seq": N}`) all invoke the same `GET /api/v1/workspaces/{id}/sync?since={seq}` path.
- **Event-based timers:** Running timers store UTC `started_at` / `ended_at` in `time_segments`, never ticking elapsed counters. At most one open segment (`ended_at IS NULL`) per member per workspace.
- **Online-only global operations:** Creating/finalizing/voiding invoices, submitting/approving/returning weekly timesheets, and managing clients/projects/rates/roles/invites require connectivity. Time tracking, editing unlocked own entries, and reading cached data work offline via an idempotent FIFO outbox.
- **Role isolation:** `member` users must never receive `member_cost_rates`, `invoices`, `invoice_line_items`, unassigned projects, other members' time entries, or `billable_rate_cents` / `cost_rate_cents` values in sync or API responses.
- **Rate snapshots:** Unlocked/uninvoiced entries compute rates from project/task/person rules and effective-dated `member_cost_rates`. Once approved or invoiced, `billable_rate_cents` and `cost_rate_cents` are frozen.
- **Self-hosted has zero SMTP:** Self-hosted servers use one-time invite links/codes generated inside the macOS app (no SMTP config).

## UI & Copy Standards
- Follow native macOS (Sequoia/Tahoe) and iOS (iOS 26+) HIG: `NavigationSplitView`, unified `NSToolbar`, `Form(.grouped)`, native `NSAlert`, `List(.insetGrouped)`, real SF Symbols, rounded play/stop icon buttons (no word labels on play/stop), no web-style bordered input boxes or labels-on-labels clutter.
- Timbre-style macOS window lifecycle: closing the main window flips `NSApp.setActivationPolicy(.accessory)`, opening flips `.regular`. Invoke Sparkle directly from the main window, never from a modal `.sheet`.
- Onboarding is completely self-contained and never navigates into Settings.
- All user-facing errors must be plain-language and actionable. Never surface raw Go/Swift error chains, URLs, internal IDs, HTTP paths/status codes, or stack traces in the UI.

## Testing Standard
- Every test must guard a real invariant, failure mode, or boundary behavior through real collaborators (real `:memory:` SQLite, real HTTP handlers, real in-memory GRDB).
- Run Go tests with `-race`. Keep PR CI under 5 minutes.
- Banned: screen-rendering UI tests (XCUITest, ViewInspector, Playwright CI suites), mock tautologies, copy/error-string assertions, coverage-padding smoke tests, and `time.Sleep` waits.

## Unified Changelog Standard
- PRs add plain 1-line end-user notes in `changelogs/unreleased/<channel>/<slug>.<type>.md` (`channel`: `macos`, `ios`, `server`; `type`: `added`, `changed`, `deprecated`, `removed`, `fixed`, `security`).
- Canonical summary buckets: `performance-improvements.changed.md` and `various-bug-fixes.fixed.md`.
- PRs never edit `changelogs/<channel>.json`; only `scripts/release.sh` compiles unreleased fragments into JSON and deletes consumed files.
