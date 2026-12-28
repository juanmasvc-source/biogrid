# ADR-0006: The Server Decides Whether a Shift Is On

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

On the first Android test the shift turned itself on after sign-in (reported by the maintainer). The cause: `profiles.on_shift` is stored on the server, stays `true` when the app is closed, killed, or uninstalled without signing out, and the app showed that stored value. Nothing ended such a shift.

The maintainer set these rules: a password sign-in always leaves the shift off; signing out turns it off; reopening with a saved session keeps it only when the last location is at most 10 minutes old, with a notice; the server ends shifts without a location for more than 10 minutes; an accepted pickup is kept and a pending offer is declined. `biogrid-dev` has no `pg_cron`.

Related gaps: `GAP-021` (location only during active shifts), `GAP-025`.

## Decision

1. **The server ends stale shifts** (`0014`): no location for `shift_timeout()` (10 min), counted from the later of the last location and the moment the shift was turned on. `process_expired_offers()` does it, so the existing cron job and the open screens cover it, and `sync_shift()` does it for the caller.
2. **A stale shift cannot be revived** by sending a location; it has to be turned on again.
3. **The app asks, it does not assume.** The recycler screen calls `sync_shift()` when it opens, on return to the foreground, when the connection comes back, and every 30 seconds. A stored "on" is shown only after the server confirms it.
4. **A password sign-in ends the shift** before the profile is read. If that fails, the app shows a retry instead of going on.
5. **A shift belongs to the login session that turned it on** (proposed by the agent, accepted by the maintainer). A second device sees "active on another device" and its predecessor cannot send locations.
6. **Reopening the app also ends a shift that has not sent any location yet** (the agent's reading of the reopen rule, accepted by the maintainer).

## Alternatives Considered

- **End the shift when the tab or app closes:** browsers and Android give no reliable moment for it, and a killed app runs nothing.
- **Only the app turns it off when it opens:** a shift of a lost, broken, or uninstalled phone would stay on.
- **`pg_cron` only:** does not work in `biogrid-dev`.
- **A heartbeat separate from the location:** a shift without a location receives no offers, so it would keep alive something useless.

## Consequences

- A forgotten shift ends by itself. In `biogrid-dev` it ends when some screen is open; until then dispatch already skips locations older than 3 minutes, so it receives no offers.
- Until the Android app reports location in the background (`ADR-0005`, part 2), a shift ends after 10 minutes with the app in the background or the phone locked, if location reports stop then. This has not been measured.
- `0014` must be applied before the matching app version is used. It adds two columns to `profiles` that only the server writes.
- The screen makes one more small request every 30 seconds while the recycler screen is open.
