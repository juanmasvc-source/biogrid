# ADR-0011: Unattended Pickups

- **Status:** Accepted (by the maintainer on 2027-01-02, after trial 20)
- **Date:** 2027-01-02
- **Extends:** [ADR-0003](ADR-0003-dispatch-queue-and-pickup-deadline.md) (what happens after a request expires)

## Context

When nobody takes a request, it ends as `expired`. The kitchen read a short text, and nobody else knew (`GAP-002`). In the field test, the team runs the plant screen and can solve a case by hand, if it sees it.

**When a request really becomes `expired`** (read in `0012` and `0014`, and checked by `U01`–`U03`):

| Case | When |
| --- | --- |
| Nobody eligible: no recycler on shift within 5 km with a location of the last 3 minutes, or the bin has no location | At once, inside the kitchen's request |
| Every eligible recycler was asked in this round and declined, did not answer, or ended the shift | After the last one |
| 5 offers in the round | After the fifth, even if someone else is free |
| Every eligible recycler is busy | After 10 minutes of waiting |
| An accepted pickup is released or overdue | The search starts again, and can end in any of the cases above |

An expired **offer** is not an expired request. Cancelled and rejected requests are not unattended. Without a cron job (`biogrid-dev`), a search ends only while some open app runs the sweep.

## Decision

Made by the maintainer: items 1, 2, 3, and 6. The rest are agent choices, accepted with this ADR.

1. **Kitchen:** "Nadie pudo recoger el pedido de las HH:MM. El equipo puede verlo. Puedes volver a pedir." and the button "Volver a pedir", with the usual conditions (80-90 % and confirmed clean), which the server checks. The time tells a new failed attempt from the one before.
2. **Plant screen:** "Recogidas sin atender", with the kitchen's name, the bin, the time of the last request, and the attempts; oldest first.
3. **Data only through `get_unattended_pickups()`** (`0018`), `SECURITY DEFINER`, for the `plant` role alone, not even `admin`. No table policy changes. It returns no coordinates, zone, QR code, or people. New for the plant: the names of kitchens with an unattended case.
4. **When a case leaves the list:** the bin has a new request, or it was emptied. A QR collection always belongs to a new request, so "collected" also has to cover a bin that the team takes by hand: the kitchen marks it "Vacío".
5. **Attempts** are the kitchen's consecutive requests without a recycler since the bin was last emptied, collected, or rejected for contamination (somebody did go). They are not the recyclers asked. Cancelled requests neither count nor restart the count.
6. **No automatic retries and no push notifications to the team** for now.
7. **The plant screen reads the list every 15 seconds and also runs the sweep.** RLS hides these requests from the plant, so Realtime cannot announce them.

## Alternatives Considered

- **A policy so that the plant reads `pickup_requests`, `bins`, and `organizations`:** it would show all columns, including coordinates.
- **A view:** it also runs with its owner's rights, and it cannot refuse a wrong role with an error.
- **A new status or table for cases:** the list follows from what is already stored, so it cannot disagree with it.
- **A "solved" button for the team:** useful if kitchens forget to mark "Vacío". Review it after the field test.
- **The latest request by time alone:** `created_at` is the start of the transaction. With two almost simultaneous requests, the one being searched can carry the earlier time. This was reproduced with two sessions, so an active request always hides the case.

## Consequences

- **Apply `0018` before merging.** Every push to `main` deploys. Without it, the plant list shows an error (weighing still works), and the kitchen reads that the team can see a case that it cannot see.
- The team learns of a case only with the plant screen open.
- A case stays until the kitchen asks again or marks "Vacío".
- If a kitchen marks "Vacío" from one device within milliseconds of asking from another, the case can stay listed until the next request or "Vacío".
- **Pending (`GAP-002`):** notifying the team, retry rules, a maximum time for a full bin, and measured waiting times.
- **Checked on a local PostgreSQL 17 with PostGIS and imitations of Supabase Auth, Vault, and `pg_net`:** 136 checks `PASS`, races between sessions, and 24 sessions for 30 seconds (`docs/TEST-MATRIX.md`, section 12). Then confirmed by the maintainer in `biogrid-dev` (2027-01-02): `0018` applied, 136 checks `PASS`, and trial 20 passed on a phone with the APK of the branch. `0018` was applied in production that day, without the checks.
