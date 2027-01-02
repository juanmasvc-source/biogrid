# ADR-0003: One Offer per Recycler, Waiting Queue, and Pickup Deadline

- **Status:** Accepted (by the maintainer on 2026-12-23)
- **Date:** 2026-12-23
- **Amended by:** [ADR-0008](ADR-0008-offer-push-notifications.md) on 2027-01-01 (proposed): an offer lasts 60 s

## Context

The maintainer's trials in `biogrid-dev` showed four failures in dispatch (`GAP-002`):

1. Two nearly simultaneous requests reached the same recycler. The second was hidden while its 30 seconds ran out.
2. An accepted pickup had no deadline, so the kitchen's bin stayed blocked.
3. Signing out or ending the shift left an unanswered offer hanging.
4. Without the cron job (`biogrid-dev`), nobody closed the offers of a recycler who left.

## Decision

Implemented in `0012` and `0013` (applied in `biogrid-dev` and in production, confirmed on 2026-12-23). Limits are configuration functions.

1. **One offer per recycler.** A recycler has at most one pending offer, and none with an accepted pickup. To create an offer, the server locks the recycler's `profiles` row with `FOR NO KEY UPDATE SKIP LOCKED`, checks again that they are free, and inserts. A partial unique index is the last guarantee.
2. **Waiting queue.** If every eligible recycler is busy, the request stays `pending_offer` without an offer for at most 10 minutes per round (`max_recycler_wait()`). A recycler who becomes free gets the **nearest** waiting request; the periodic sweep retries the **oldest** first. With nobody eligible, the request expires at once, as before.
   **Offer window (amended, `0016`):** a recycler has **60 seconds** to answer (`offer_window()`); it was 30. A notification takes some seconds to arrive, and the phone has to be unlocked. With at most 5 offers per round, a request that nobody answers now runs out after 5 minutes, not 2.5.
3. **Deadline and release.** An accepted pickup must be collected within 2 hours (`pickup_window()`). When that passes, or the recycler calls `release_pickup`, the request starts a new round: offer cap and wait restart, and that recycler is never asked again. Recyclers who only declined may be asked again in the new round.
4. **Leaving.** Ending the shift declines the pending offer in a database trigger. An accepted pickup is kept unless the recycler chooses to release it; its QR works off shift.
5. **One sweep.** `process_expired_offers()` keeps its name, so the `0005` job is unchanged, and now closes overdue offers, pickups, and waits. The open kitchen and recycler screens also call it every 10 seconds. The app does not know whether a cron job exists; in production the extra calls are harmless.
6. **Less visible to recyclers.** The waiting notice gives only rounded distance and zone, and only while answering an offer. Recyclers read `pickup_requests` only after accepting.

**Lock order:** requests before offers. A transaction that holds one request takes others only with `SKIP LOCKED`. Nobody waits for a `profiles` row while holding a request.

## Alternatives Considered

- **New `waiting` status:** clearer, but a new enum value must be committed before use and every status rule and policy would change. A timestamp on `pending_offer` is enough.
- **Only the unique index:** it stops two offers, but not an offer to someone who has just accepted a pickup.
- **Advisory locks:** work, but are invisible in the schema and easy to forget.
- **Strict oldest-first for everyone:** longer trips; the 10-minute limit already bounds the wait.
- **Enabling cron in `biogrid-dev`:** its absence is how the test scripts tell it from production.

## Consequences

- No request can stay in a non-terminal state without a deadline, as long as something runs the sweep.
- `0012` must be applied **before** using the new app version: it reads the new columns.
- `0012` closes duplicate offers and gives pickups already accepted 2 hours from that moment.
- A recycler who misses the deadline by a minute loses the pickup. Two hours is a team estimate to review in the Field test.
- Concurrency was exercised in a separate review on a local copy (24 sessions, 182,000 actions) with no deadlocks or invalid states (`docs/TEST-MATRIX.md`).
