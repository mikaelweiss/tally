# Tally

Open-source native macOS and iOS time tracker inspired by classic Harvest.

- No Stripe, billing, or paywalls.
- Xcode project is generated: run `xcodegen` in `apple/` after editing `apple/project.yml`.
- Never surface raw Go/Swift error chains, URLs, internal IDs, HTTP paths/status codes, or stack traces in the UI.

<important if="you are changing the server, sync, time entries or invoices">

- Every workspace on the server increments one monotonic `sync_seq` inside the same SQLite write transaction as every mutation. Deletes are soft deletes (`deleted_at` + bumped `sync_seq`).
- `member` users must never receive `member_cost_rates`, `invoices`, `invoice_line_items`, unassigned projects, other members' time entries, or `billable_rate_cents` / `cost_rate_cents` values in sync or API responses.
- Once approved or invoiced, `billable_rate_cents` and `cost_rate_cents` are frozen.
- At most one open segment (`ended_at IS NULL`) per member per workspace.
- Self-hosted servers use one-time invite links/codes generated inside the macOS app (no SMTP config).
</important>

<important if="you are changing the Mac or iPhone app">

- Code the sandbox blocks (reading `~/.ssh`, Sparkle) stays behind `MAC_APP_STORE`.
- Rounded play/stop icon buttons (no word labels on play/stop).
- Invoke Sparkle directly from the main window, never from a modal `.sheet`.
</important>

<important if="you are making a change a user can see">

- PRs add plain 1-line end-user notes in `changelogs/unreleased/<channel>/<slug>.<type>.md` (`channel`: `macos`, `ios`, `server`; `type`: `added`, `changed`, `deprecated`, `removed`, `fixed`, `security`).
- Canonical summary buckets: `performance-improvements.changed.md` and `various-bug-fixes.fixed.md`.
</important>
