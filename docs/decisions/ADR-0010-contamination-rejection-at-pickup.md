# ADR-0010: Contamination Rejection at Pickup

- **Status:** Accepted (by the maintainer on 2027-01-02, after trial 19)
- **Date:** 2027-01-02
- **Extends:** [ADR-0003](ADR-0003-dispatch-queue-and-pickup-deadline.md) (pickup lifecycle and lock order)

## Context

The recycler checks the bin at pickup, but the app had no way to say that it was contaminated: they could only collect it or use "No puedo recoger", which sends another recycler to the same bin and leaves no trace of the cause. The field test must measure rejections (`GAP-003`, `GAP-024`). The maintainer asked for a rejection with a reason from a short list and an optional note, with confirmation; no batch; the kitchen sees the reason and confirms the quality again before asking; rules on the server; no photo yet, and no rejection at the plant yet.

Scenarios: `docs/TEST-MATRIX.md`, section 11.

## Decision

1. **The rejection closes the request** as `rejected_contaminated` (the status exists since `0001`). It is final, and no other recycler is sent. The recycler becomes free for the next request.
2. **Three read-only columns in `pickup_requests`** (`0017`): `rejection_reason`, `rejection_note`, `rejected_at`. A `CHECK` ties them to the status in both directions. Who rejected is `accepted_by`, and the existing trigger logs the event with its actor. The RLS policies already give the right access: the kitchen that owns the bin, the recycler who accepted, and admin.
3. **Reasons:** plastic, glass, metal, other. They are the materials of the kitchen's own clean check. One reason, the main one, so that they can be counted.
4. **Only through `reject_pickup()`**, by the recycler who accepted, on or off shift, and before the deadline, as with the QR. Repeating it returns `rejected` and keeps the first reason, so a lost reply is harmless.
5. **The kitchen must confirm again.** The rejection sets `clean_confirmed = false`, and the insert policy of `0002` already requires it. The fill level stays, because the bin was not emptied.
6. **The server closes a race.** A request sent at the same instant as a rejection waited for it and then passed with the confirmation already withdrawn. This was reproduced with two sessions, and the same could happen with a QR collection. `bin_ready_for_request()` now locks the bin and reads it again.
7. **The note is about the material.** At most 140 characters, labelled "Detalle del material", with an example about materials and a request not to write names, phones, or addresses. Nothing checks its contents.

## Alternatives Considered

- **A separate `pickup_rejections` table:** it would need its own policies and a join on both screens, for at most one row per request.
- **Searching for another recycler:** the next one would find the same bin.
- **Free text only:** it cannot be counted and invites personal data.
- **Blocking notes that look like a phone or an email:** easy to get around, and it could refuse a valid note. Review the real notes after the field test.
- **Requiring the QR scan to reject:** it would prove that the recycler was there, but a damaged code would block the rejection. Open for the dispute design.

## Measuring

Run as the maintainer in the SQL Editor; change the dates.

```sql
SELECT
  count(*) FILTER (WHERE status = 'rejected_contaminated') AS rejected,
  count(*) FILTER (WHERE status = 'collected') AS collected,
  round(100.0 * count(*) FILTER (WHERE status = 'rejected_contaminated') / NULLIF(count(*), 0), 1) AS rejected_pct,
  count(*) FILTER (WHERE rejection_reason = 'plastic') AS plastic,
  count(*) FILTER (WHERE rejection_reason = 'glass') AS glass,
  count(*) FILTER (WHERE rejection_reason = 'metal') AS metal,
  count(*) FILTER (WHERE rejection_reason = 'other') AS other
FROM public.pickup_requests
WHERE status IN ('rejected_contaminated', 'collected')
  AND created_at >= '2027-01-15' AND created_at < '2027-02-22';
```

**This is the share of pickups rejected, not contamination by weight.** The targets in `CONTEXT.md` (`<5%` and `<3%`) are by weight and still need the sampling method of `GAP-024`.

## Consequences

- **`0017` must be in the database before an app that uses it.** It was applied in `biogrid-dev` before merging, and in production on 2027-01-02. Every push to `main` deploys, and the new kitchen screen reads the new columns: without them it cannot load the bins. Earlier app versions keep working with `0017`.
- The kitchen learns of a rejection only with its screen open. It has no notifications.
- The server requires a new confirmation, but cannot know whether the bin was really corrected.
- A recycler could reject without having gone. The rejection has an actor and a time, but no evidence.
- **Pending (`GAP-003`):** a photo, with its consent and storage policy; rejection at the plant (`disputed_contaminated`); disputes and re-training; how long notes are kept (`GAP-021`).
- **Checked on a local PostgreSQL 17 with PostGIS and imitations of Supabase Auth, Vault, and `pg_net`:** 126 checks `PASS`; six races between two sessions; and 24 sessions for 40 seconds (48,743 actions, 2,040 rejections) without deadlocks, rejected requests with a batch, or requests without a confirmation.
- **Confirmed by the maintainer in `biogrid-dev` (2027-01-02):** `0017` applied, 126 checks `PASS`, and trial 19 passed on a phone (APK of the branch) and on the web. Applied in production the same day (maintainer).
