# TEST-MATRIX.md — Every Action Against Every State

Covers dispatch, collection, and weighing with migrations `0012` and `0013` (`ADR-0003`, `Accepted`), the shift lifecycle of `0014` (`ADR-0006`, `Accepted`, section 8), and background location in the Android app (`ADR-0007`, section 9).

> **What has been run (2026-12-23):**
> - `vitest`, typecheck, lint, and build pass.
> - Confirmed by the maintainer: `run_all_checks.sql` in `biogrid-dev` with `0012` and `0013` gave **86 rows, all `PASS`**, and the manual trials marked "Passed" in section 6 worked.
> - Separate review reported by the maintainer: on a local copy with PostgreSQL 16 and PostGIS, the 86 checks passed, and so did a run of 182,000 actions with 24 sessions, without deadlocks or invalid states.
> - Confirmed by the maintainer on 2026-12-28, on a real Android phone with the installed app: GPS location, offer arrival, QR scan with the camera, and "Recogida" on the kitchen screen.
> - Also confirmed by the maintainer on 2026-12-28, on a real Android phone: the new offer sound and vibration, and the "Actualizar" notice.
> - Confirmed by the maintainer on 2026-12-28, with the Android test APK: icon, sign-in, location, offer with sound and vibration, QR scan with the camera, the map, the Back button, and the header. **Failed:** the shift turned on by itself after signing in (section 8).
> - Confirmed by the maintainer on 2026-12-28: `0014` applied in `biogrid-dev`, and `run_all_checks.sql` there gave **97 rows, all `PASS`**.
> - Confirmed by the maintainer on 2026-12-29: `0015` applied in `biogrid-dev`, and `run_all_checks.sql` there gave **107 rows, all `PASS`**. On 2027-01-02 the maintainer confirmed `0015` and `0016` applied in production; **the checks were not run there**.
> - Confirmed by the maintainer on 2026-12-29, on a real phone: the native background location (trials 12 and 13).
> - On 2027-01-01, `0016` and the 116 checks ran on a local PostgreSQL 19 with PostGIS (PGlite) and **imitations** of Supabase Auth, Vault, and `pg_net`: all `PASS`. The maintainer then set up `biogrid-dev` and passed trial 15 there; the 116 checks there were all `PASS` too (confirmed by the maintainer on 2027-01-01).
> - **Not tested yet:** the change of sound channel when the app is updated over an earlier version (N34), an offer without the full-screen permission (N33), anything on an iPhone, the parts of trial 12 marked as not reported, and two real sessions racing on `0015`.

## How to read "Verified by"

| Mark | Meaning | Status |
| --- | --- | --- |
| `V:file` | Automated test in `app/src/**/file.test.ts(x)` | **Run, passes** |
| `S:id` | Check in `supabase/tests/run_all_checks.sql` | **Run in `biogrid-dev`, all `PASS`** (136 rows with `0018`, confirmed by the maintainer on 2027-01-02). The 8 rows of `0019` have run only on a local copy (section 13) |
| `J:File` | Unit test of the native requests (`app/android/app/src/test/`), without a phone | **Run by the APK workflow, passes** |
| `C` | Code review only | Read, not run |
| `M:n` | Manual trial in section 6 | See the result of each trial |

## States

| Short name | Request | Offer / batch |
| --- | --- | --- |
| **None** | no active request | — |
| **Offer** | `pending_offer` | one `offered` offer, 60 s (30 s before `0016`) |
| **Waiting** | `pending_offer`, `wait_started_at` set | no offer; every eligible recycler is busy; at most 10 min |
| **Accepted** | `accepted`, `pickup_deadline` in 2 h | offer `accepted` |
| **Overdue** | `accepted`, deadline passed, not swept yet | lasts until the next sweep (about 10 s) |
| **Collected** | `collected` | batch `in_transit` |
| **Weighed** | `collected` | batch `weighed` |
| **Cancelled** / **Expired** | terminal | offers closed |
| **Rejected** | `rejected_contaminated`, terminal (`0017`, section 11) | offer `accepted`, no batch |

"Searching again" is **Offer** or **Waiting** with `dispatch_round` > 1.

---

## 1. Kitchen

| # | Action | State | Expected | Verified by |
| --- | --- | --- | --- | --- |
| K01 | Request | None, Collected, Weighed, Cancelled, Expired | New request in round 1. Needs 80-90 % and clean | `S:P04` `S:R05` `V:pickupRules` |
| K02 | Request | Offer, Waiting, Accepted, Overdue | Button hidden; server refuses (one active request per bin) | `V:pickupRules`, index in `0001` `C` |
| K03 | Request | None, a recycler is free | Offer to the nearest one | `S:D01` |
| K04 | Request | None, all eligible are busy | Waiting; "Buscando recicladora" | `S:W02` `S:W04` `V:pickupRules` |
| K05 | Request | None, nobody eligible | Expired at once; section 12 | `S:D13` `S:U01` |
| K06 | Cancel | Offer | Cancelled; offer closed; the recycler gets the nearest waiting request | `S:P06` `S:D16` `S:W10` |
| K07 | Cancel | Waiting | Cancelled; never offered afterwards (only `pending_offer` is dispatched) | `C` |
| K08 | Cancel | Accepted, Overdue, Collected, Weighed | No button. A late click changes 0 rows and says the request changed | `C` (RLS policy) |
| K09 | Cancel | Cancelled, Expired | No button | `C` |
| K10 | See status | Accepted | "Aceptada, recogen antes de las HH:MM" | `V:pickupRules` |
| K11 | See status | Overdue, searching again | "Buscando otra recicladora" | `V:pickupRules` |
| K12 | Change level or clean check | Offer, Waiting, Accepted, Overdue | Locked in the app only; the server does not enforce it (known) | `C` |
| K13 | Set status by hand (API) | any | Refused, except cancelling a pending request | `S:R04` `S:G08` |

## 2. Recycler

| # | Action | State | Expected | Verified by |
| --- | --- | --- | --- | --- |
| R01 | Accept | Offer | Accepted, 2-hour deadline | `S:D04` `S:L01` |
| R02 | Accept | Offer past 60 s | "Se acabó el tiempo"; next recycler | `S:D09` |
| R03 | Accept | Cancelled, or taken | "Ya no está disponible" | `S:D05` `V:offerRules` |
| R04 | Accept | someone else's offer | `42501` | `S:D03` |
| R05 | Decline | Offer | Next recycler; the caller gets the nearest waiting request | `S:D10` `S:W05` `S:W06` |
| R06 | Decline | last eligible recycler | Expired | `S:D11` |
| R07 | Accept / decline | Waiting, Accepted, Overdue, Collected, Weighed, Expired | No offer card; a late call returns `already_taken` or `expired` | `S:D05` `C` |
| R08 | See waiting notice | Offer, another request waits | "Otra solicitud en espera · X m · zona"; two columns only | `S:W09` `V:cards` `V:recyclerApi` |
| R09 | See waiting notice | no offer, Accepted | Nothing | `S:W09` `V:recyclerApi` |
| R10 | "No puedo recoger" | Accepted | Asks to confirm; then searching again, never the same recycler | `S:L04` `S:L05` `S:L07` `V:cards` |
| R11 | "No puedo recoger" | Accepted, nobody else eligible | Expired; the kitchen can ask again | `S:L06` |
| R12 | "No puedo recoger" | Overdue | Card already hidden; a late call releases it | `C` |
| R13 | "No puedo recoger" | Collected, Weighed, Cancelled, or not theirs | `not_active`; nothing changes | `S:L04` `C` |
| R14 | Scan the right QR | Accepted, on or off shift | Collected, bin empty, free for the next waiting request | `S:Q02` `S:S02` `S:W11` |
| R15 | Scan the right QR | Overdue | `55000`, "Se acabó el plazo"; the app also asks the server to hand it over. With `0019`: `overdue` (section 13) | `S:L02` `S:F05` |
| R16 | Scan the right QR | Searching again, Collected, Weighed, Cancelled, Expired | `P0002`. With `0019`: `not_active`, or `collected` for their own recorded pickup (section 13) | `S:Q02` `S:L03` `S:F04` `S:F06` |
| R17 | Scan a wrong or blank code | Accepted | `P0002` / not sent; pickup unchanged | `S:Q01` `V:qrRules` |
| R18 | See time left | Accepted | "Recoge antes de las HH:MM"; warning from 30 minutes before | `V:pickupDeadline` `V:cards` |
| R19 | Do nothing | Offer | Expires after 60 s; next recycler | `S:D12` |
| R20 | Do nothing | Accepted | After 2 h: another recycler; "Se acabó el plazo para recoger" | `S:L03` `V:workNotices` |
| R21 | Turn shift on | requests waiting | The next sweep (within 10 s) offers the oldest | `S:W07` |
| R22 | Turn shift on | has an accepted pickup | No offers until it ends; the app says so | `S:W04` `C` |
| R23 | Turn shift off | None | Off; location deleted | `S:S01` |
| R24 | Turn shift off | Offer | Server declines it; next recycler | `S:S01` `S:S03` |
| R25 | Turn shift off, **keep** | Accepted | Off; pickup, deadline and QR still work | `S:S02` `V:leaveShift` |
| R26 | Turn shift off, **release** | Accepted | Off first, then released | `V:leaveShift` `S:L04` |
| R27 | New offer arrives | on shift, app open | One chime and a long vibration, repeated every 3 s while the offer is open, never two at once | `V:offerAlert` `V:useRecyclerWork` `M:4` |
| R28 | Accept, decline, offer expires or disappears, shift off, sign out, or screen closed | Offer, ringing | Sound and vibration stop at once | `V:offerAlert` `V:useRecyclerWork`; the shift and sign-out taps `C` `M:4` |
| R29 | Open or reload the app without tapping | On shift | "Activar sonido y vibración" is shown while the browser blocks them; a tap hides it, and an open offer starts ringing | `V:AlertUnlock` `V:offerAlert` `M:4` |

## 3. Plant

| # | Action | State | Expected | Verified by |
| --- | --- | --- | --- | --- |
| T01 | See arriving batches | before Collected | Not listed | `C` (RLS needs a batch) |
| T02 | Weigh | Collected | Weighed; moves to "Pesados hoy" | `S:Q06` `V:plantApi` |
| T03 | Weigh | Weighed | `55000`, "ya fue pesado"; weight unchanged | `S:Q07` `V:weighingRules` |
| T04 | Weigh with invalid values | Collected | Refused by the app and by the server | `S:Q05` `V:weighingRules` |
| T05 | Weigh as another role | Collected | `42501` | `S:Q04` `S:Q08` |
| T06 | Close the shift, release, or miss a deadline | Collected, Weighed | No effect: only `accepted` requests are reopened | `C` |

## 4. System (cron in production; open apps in `biogrid-dev`)

| # | Event | Expected | Verified by |
| --- | --- | --- | --- |
| Y01 | Offer past 60 s | Closed; next recycler | `S:D12` |
| Y02 | Waiting, a recycler becomes free | They get the **nearest** waiting request | `S:W05` `S:W06` |
| Y03 | Waiting, general retry | **Oldest** request first | `S:W07` |
| Y04 | Waiting for 10 min | Expired | `S:W08` |
| Y05 | Waiting, the only eligible recycler leaves | Expired (nobody eligible) | `C` |
| Y06 | Pickup past 2 h | Searching again | `S:L03` |
| Y07 | Request without an offer and not waiting (left by the `0012` cleanup) | Dispatched by the next sweep | `C` |
| Y08 | Sweep runs twice or in parallel | Second run changes nothing; locked rows are skipped | `S:D12` `S:L03` `C` |
| Y09 | Kitchen screen with an active request; recycler screen on shift or with a pickup | Sweep at once and every 10 s, never overlapping | `V:dispatchSweep` |

## 5. Interruptions, by role

| # | Interruption | Kitchen | Recycler | Plant |
| --- | --- | --- | --- | --- |
| X01 | **Double click** | Buttons disabled while sending; the index refuses a second request (`C`) | One answer, scan, or release at a time; a repeated release names its request, so it cannot touch another (`V:singleFlight` `S:L04`) | One weighing at a time (`V:singleFlight` `S:Q07`) |
| X02 | **Two at once** | Two kitchens: two recyclers, or one waits (`S:W01` `S:W02`; real race `M:2`). Cancel against accept: the row lock lets one win (`C` `M:3`) | Two dispatchers for one recycler: profile lock, new check, unique index (`S:W03`; real race `M:2`) | Two operators: the second gets `55000` (`S:Q07`) |
| X03 | **Sign out** | Request continues; status shown after signing in (`C`) | Shift off. Offer: declined with the shift (`S:S01`). Accepted: asks keep or release; a failed release keeps the session open (`V:leaveShift`) | No effect (`C`) |
| X04 | **Close the tab** | Request continues. In `biogrid-dev` somebody must have an app open for deadlines to run (`C`) | Offer expires in 60 s; no new offers 3 min after the last location (`S:D13`). The server ends the shift after 10 min (`S:S05`, section 8). Accepted: 2-hour deadline (`S:L03`) | Typed weights are lost, nothing was sent (`C`) |
| X05 | **Offline, request not sent** | "No hay conexión"; nothing changes (`C`) | Same (`V:recyclerApi` `V:qrRules`) | Same (`V:weighingRules`) |
| X06 | **Offline, reply lost** | The list is read again; a repeated request is refused (`C`) | Accept, release, or scan that did work is recognised after re-reading (`V:workNotices` `V:qrRules`) | Second try says "ya fue pesado" (`V:weighingRules`) |
| X07 | **Session expired** | "Tu sesión venció" on actions (`C`) | Same, or the login screen. The offer expires in 60 s, dispatch skips them after 3 min, the server ends the shift after 10 min (`S:S05`), and the next sign-in leaves it off (`V:AuthProvider`) | Same (`V:weighingRules`) |
| X08 | **Reload** | State read from the server; sweep at once (`V:dispatchSweep` `C`) | Shift (section 8), offer, pickup, and deadline read from the server. **Sound and vibration may need one tap after a reload** (browser rule); a button asks for it (`V:AlertUnlock` `M:4`) | List read again (`C`) |

---

## 6. Manual trials for `biogrid-dev`

Results confirmed by the maintainer on 2026-12-23, except trials 4 and 9 (2026-12-28).

1. **Queue** (passed: one offer and the waiting notice)**:** one recycler on shift. Request from both kitchens. The recycler sees one offer and "Otra solicitud en espera". Decline: the second one arrives.
2. **Real race** (not tried by hand; concurrency was covered by the 24-session run)**:** two SQL sessions, each `BEGIN` and insert a request for a different bin with one free recycler, then `COMMIT` both. Expect one offer and one waiting request, and no error or deadlock.
3. **Cancel against accept** (cancelling with an open offer passed; pressing both at the same time was not reported)**:** press both at the same time. Expect one winner and a clear message on the other screen.
4. **Alert** (sound and vibration passed on Android on 2026-12-28; iPhone not tested)**:** on an Android phone and an iPhone, turn the shift on and receive an offer. Expect one chime every 3 seconds that stops at once on accept, decline, expiry, shift off, and sign-out. Then close and reopen the app: tap "Activar sonido y vibración" if it appears; it must disappear, and an open offer must start ringing. iPhones do not vibrate.
5. **Release** (passed)**:** accept, "No puedo recoger". The kitchen sees "Buscando otra recicladora"; a second recycler gets the offer.
6. **Deadline** (passed)**:** accept, then in the SQL Editor set `pickup_deadline = now() + interval '1 minute'` for that request. Expect the warning, then the handover, and the QR rejected.
7. **Leaving** (passed)**:** with an accepted pickup, turn the shift off and sign out, trying keep, release, and cancel.
8. **Closed app** (passed)**:** close the recycler tab with an offer open. The kitchen screen moves the request on in about 40 s.
9. **Camera scan** (passed on Android; iPhone not tested)**:** collect an accepted pickup by scanning the bin QR with a real phone.
10. **Android app** (passed on 2026-12-28 except the shift turned on by itself after sign-in)**:** install the test APK (`docs/DEPLOY.md`, section 8). Sign in; turn the shift on and allow location; receive an offer and check sound and vibration (tap "Activar sonido y vibración" if it appears); collect by scanning the QR and allow the camera; try "Abrir en el mapa" and the Back button; and check that the header is not hidden under the status bar.
11. **Shift lifecycle** (**not tested**)**:** (a) turn the shift on, close the app without signing out, sign in again: off. (b) Turn it on, kill the app, reopen within 10 minutes: on, with "Tu turno sigue activo". (c) Same, reopen after 11 minutes: off, with a notice. (d) Turn the GPS off with the app open for 11 minutes: the shift turns off. (e) Turn it on in a second device: the first one shows off. (f) Repeat (b) with an accepted pickup after 11 minutes: the pickup is still there.
12. **Background location** (**passed with the native design on 2026-12-29**, reported by the maintainer: (a) to (h), (j), and (l); how long airplane mode and GPS were off was not said. **Not reported:** (i) and (k). The first design had failed (b) and (c) that day. It needs `0015` in `biogrid-dev`). Watch the time of the fake recycler's row in `recycler_locations` in the `biogrid-dev` table editor (the time only; never copy the coordinates anywhere): it must never fall more than 60 s behind. (a) Turn the shift on and allow location and notifications: the notification appears. (b) Minimize for 10 minutes. (c) Lock the screen and leave the phone still for 10 minutes. (d) Turn the shift off: the notification goes and the row is deleted. (e) Sign out while on shift. (f) Close from recents: the notification goes; reopen within 10 minutes: shared again. (g) Airplane mode for 2 minutes, then off; and once for 11 minutes. (h) GPS off for 2 minutes, then on. (i) Deny notifications: the warning, and no updates while minimized. (j) Leave it on shift over an hour, minimized, so the access token is renewed. (k) Turn the shift off from the SQL editor while minimized: the notification goes within a minute. (l) While minimized, sign in as the same recycler on another device: the notification goes within a minute.
13. **Background diagnostics** (passed on 2026-12-29: 21 of 21 uploads with the phone locked for 10 minutes; **the card was removed afterwards**). A temporary card counted what happened while the app was hidden. It found the cause of the first failure and confirmed the second design (`ADR-0007`).
14. **Offer while minimized** (passed on 2026-12-29, reported by the maintainer)**:** with the shift on and the app minimized, the recycler receives an offer. There is still no notification of it (part 3, FCM).

## 7. Findings of the review

Fixed in this branch:

- A lost reply to accept, release, or scan was reported as a failure although the server had done it.
- A recycler with any offer, even a declined one, could read the `pickup_requests` row: its `bin_id` gives the kitchen name through `recycler_nearby_bins` before acceptance, and `accepted_by` shows who took it (`0013`, `S:R12`).
- With an accepted pickup the screen said "Esperando una nueva recolección", although none can arrive.
- Reopening a request during somebody's sweep would have recorded that person as the actor (`S:L03`).

Known and not changed:

- `recycler_nearby_bins` shows the kitchen name to any recycler on shift within 5 km, by design (`ADR-0002`). Its fill level and distance can hint at which kitchen an offer is from. The app does not use this view.
- The server does not stop a kitchen from changing the fill level during an active request (K12).
- The kitchen cannot cancel an accepted request; it waits at most 2 hours.
- A busy recycler whose phone stops reporting for 3 minutes is no longer eligible, so a request waiting only for them expires early.
- With nobody using the app in `biogrid-dev`, deadlines run only when a screen is opened again.

## 8. Shift lifecycle (`0014`, `ADR-0006`)

"Before" is what the code did when reviewed on 2026-12-28. The SQL checks named here passed in `biogrid-dev` (maintainer, 2026-12-28). No row has been tried on a device.

| # | Scenario | Before | Now | Verified by |
| --- | --- | --- | --- | --- |
| H01 | Password sign-in | The stored shift was shown: **on by itself** (reported) | Shift ended before the profile is read; if that fails, a retry screen | `V:AuthProvider` |
| H02 | Sign-in without internet, or wrong password | Nothing changes | Same, and nothing is left pending | `V:AuthProvider` |
| H03 | Sign out with internet | Shift off, then signed out | Same, from any screen | `V:AuthProvider` `V:endShiftThenSignOut` |
| H04 | Sign out without internet | Signed out; shift stayed on | Signed out; the server ends the shift after 10 min; the next sign-in leaves it off | `V:AuthProvider` `S:S05` |
| H05 | Reload or reopen, location at most 10 min old | On, without saying so | On after the server confirms, with a notice | `V:useShift` `S:S09` |
| H06 | Reopen after more than 10 min | On | Off, with a notice | `V:useShift` `S:S09` |
| H07 | Reopen a shift that never sent a location | On | Off, with a notice | `V:useShift` `S:S11` |
| H08 | Close or kill the app or tab | Stayed on for good | Ended by the server after 10 min; no offers after 3 min | `S:S05` `S:S06` `S:D13` |
| H09 | Uninstall | Stayed on for good | As H08; a new install needs a password sign-in, which leaves it off | `S:S05` `V:AuthProvider` |
| H10 | Sign in on a second device | Both showed it on | The sign-in ends it; the first device follows within 30 s | `V:AuthProvider` `V:useShift` |
| H11 | Turn the shift on in a second device | Both sent locations | The first shows off and its locations are refused | `S:S10` `V:useShift` |
| H12 | Session expired or revoked | Login screen; shift stayed on | Ended by the server after 10 min; the next sign-in leaves it off | `S:S05` `V:AuthProvider` |
| H13 | Location permission denied | On for good, with an error | Ended by the server 10 min after turning it on | `S:S06` `V:useShift` |
| H14 | Permission revoked or GPS off during the shift | On, no offers after 3 min | Ended after 10 min without a location | `S:S05` `V:useShift` |
| H15 | No internet during the shift | On | The screen keeps the last state; on return, off if more than 10 min passed | `V:useShift` `S:S08` |
| H16 | Return to the foreground | Sent the location | Also asks the server; a stale shift cannot be revived | `V:useShift` `S:S08` |
| H17 | Offer open when the shift ends | Declined (`0012`) | Same when the server ends it | `S:S01` `S:S05` |
| H18 | Accepted pickup when the shift ends | Kept | Kept; the QR still works | `S:S02` `S:S07` |
| H19 | No screen open anywhere | — | In `biogrid-dev` the row stays on until a screen opens, and gets no offers after 3 min. In production the cron job ends it | `S:D13` `C` |
| H20 | Phone locked, hidden tab, or Android app in the background | Location may stop | If it stops for more than 10 min, the shift ends. In the Android app, see section 9 | `C` |
| H21 | Two tabs in one browser | Each kept its own switch | Both follow the server within 30 s | `C` |

## 9. Background location in the Android app (`ADR-0007`)

Written before the code, on 2026-12-29. It states what should happen; "Verified by" says what has actually been checked. The web app and the installed PWA behave as in section 8.

| # | Scenario | Expected in the Android app | Verified by |
| --- | --- | --- | --- |
| B01 | Shift off | Nothing is shared and there is no notification | `V:useShift` `M:12` |
| B02 | Shift on | Asks for location and notifications; a persistent notification in Spanish; first location within seconds | `V:backgroundSharing` (order of the calls); dialogs and notification `M:12` |
| B03 | Shift turned off | Sharing and notification stop; the server deletes the location | `V:useShift` `V:backgroundSharing` `M:12` |
| B04 | Shift turned off without internet | The server does not get it: the shift stays on, sharing goes on, and the screen says the change failed | `V:useShift` |
| B05 | Sign out | Sharing stops at the tap, before the server answers | `V:AuthProvider` `M:12` |
| B06 | The server turns the shift off (stale, another device, by hand) | The next report (30 s) is answered `ended`: the service and its notification stop, also with the app hidden. The screen says why on return | `S:T04` `J:ReportApi` `V:useShift` `V:backgroundSharing` `M:12` |
| B07 | App minimized (Home, another app) | A location at least every 60 s, also after 5 minutes | `M:12` `M:13` (passed 2026-12-29; the first design had failed) |
| B08 | Screen off or locked | As B07 | `M:12` `M:13` (passed 2026-12-29) |
| B09 | Phone lying still | As B07: the app asks for the position every 30 s, whether or not it moved | `C` `M:12` |
| B10 | App closed from recents | Sharing and notification stop. No offers after 3 min; the shift ends after 10 min. Reopening before that shares again | `C` `S:S05` `M:12` |
| B11 | Android or the maker's battery saver kills the app | As B10 | `C` |
| B12 | Back button on the main screen | Android 12+: the app goes to the background (as B07). Older: it may close (as B10) | `C` `M:12` |
| B13 | No internet | Nothing is queued. The screen says the location was not sent and retries. Back within 10 min: goes on. Later: the server has ended the shift and sharing stops | `J:ReportApi` `S:S05` `S:T04` `M:12` |
| B14 | Location (GPS) switched off | No position is sent, never an old one. The screen asks to switch it on. The shift ends after 10 min; the service, which keeps asking, stops | `S:T04` `S:T06` `C` `M:12` |
| B15 | Location permission denied | No notification and nothing shared; the screen says how to allow it. The shift ends after 10 min | `V:backgroundSharing` `M:12` |
| B16 | Only approximate location allowed | Treated as B15: the screen asks for precise location | `C` |
| B17 | Notifications denied or blocked | Shares only while the app is on screen, and the screen says so. Never in the background without a notification | `V:backgroundSharing` `M:12` |
| B18 | Permission revoked during the shift | Android closes the app (as B10); on reopening it asks again | `C` |
| B19 | Access token expires (about 1 hour) | No effect on sharing: the report token lasts as long as the shift | `J:ReportApi` `C` `M:12` |
| B20 | Token expires without internet | The session is kept and renewed when the connection returns | `C` |
| B21 | Session revoked | The report token stops working, so the service stops; the app signs out; the server ends the shift after 10 min | `S:T04` `V:AuthProvider` |
| B22 | Phone restarted or new APK installed | Sharing does not start by itself; as B10 | `C` |
| B23 | Accepted pickup, shift turned off | Sharing stops; the pickup stays and the QR still works | `S:S02` `V:leaveShift` |
| B24 | The web view is reloaded while sharing | The service left behind is stopped before anything else | `V:backgroundSharing` |
| B25 | Offer while the app is minimized | The phone stays eligible, and with part 3 it is notified (section 10): an unseen offer expires in 60 s and goes to the next recycler | `M:14`; the expiry `S:D12` |
| B26 | A request hangs (weak signal, stalled DNS) | Given up after 20 s; the next report goes on | `J:ReportApi` `C` |
| B27 | Someone gets a report token | It writes one recycler's location, during that shift only. It reads nothing | `S:T02` `S:T03` `S:T04` `S:G12` |
| B28 | Android discards the hidden screen but not the app | Sharing goes on, with its notification. Opening the app starts it again | `C` |
| B29 | App version without `0015` in the database | The screen says that the location could not be sent; the shift ends after 10 min | `J:ReportApi` |

## 10. Push notifications of offers in the Android app (`0016`, `ADR-0008`)

Written before the code, on 2027-01-01. It states what should happen; "Verified by" says what has been checked. `E` is the test of the Edge Function, and `M:15` is the trial at the end of this section, **passed on 2027-01-01**. `M:16`, on the floating window, **passed the same day** except case (e), not reported. `M:17`, on the sound of the new channel, **passed the same day**, but does not prove the change of channel in an update.

| # | Scenario | Expected | Verified by |
| --- | --- | --- | --- |
| N01 | Offer, app minimized | Notification with our chime and vibration every 3 s: "Nueva recolección disponible" | `S:N01` `E` `J:OfferMessage`; on a phone `M:15` |
| N02 | Offer, phone locked | As N01, also on the lock screen | `M:15` |
| N03 | Offer, app closed from recents less than 3 min ago | As N01. Later there are no offers: the location is too old (`S:D13`) | `M:15` |
| N04 | App force-stopped | Nothing until the app is opened (Android rule) | `C` |
| N05 | Offer, app on screen | Only the in-app alert; no notification | `C` `M:15` |
| N06 | Tap on the notification | The app opens on the offer, and the notification goes away | `C` `M:15` |
| N07 | App opened from its icon with a notification showing | The notification goes away; the offer is on screen and rings there | `C` `M:15` |
| N08 | Accepted or declined | The notification goes away on every phone of that recycler | `S:N02` `E` `V:useRecyclerWork` `M:15` |
| N09 | Nobody answers in 60 s | The phone removes it by itself. No message is sent | `S:N02` `J:OfferMessage` `M:15` |
| N10 | The kitchen cancels | It goes away (normal priority: a sleeping phone may keep it until the deadline) | `S:N02` `E` `M:15` |
| N11 | The shift ends with an open offer | As N10; the next recycler is notified | `S:N02` |
| N12 | The closure arrives before the offer | The offer is not shown | `C` |
| N13 | The message arrives late | FCM drops it after the deadline; if it was delayed, it shows only for the time left | `E` `J:OfferMessage` |
| N14 | The phone's clock is wrong | The notification still ends, at most 60 s after it arrives | `J:OfferMessage` |
| N15 | Next offer right after the previous one | Replaces it and sounds again | `C` `M:15` |
| N16 | Contents | Event, offer id, and seconds. No address, name, zone, distance, or coordinate | `E` `S:N01` |
| N17 | Sign out | The phone is unregistered and its row deleted with the session; no more notifications | `S:N04` `V:AuthProvider` `M:15` |
| N18 | Session revoked or ended from another place | The row goes with the session | `S:N04` |
| N19 | Another recycler signs in on the same phone | The device becomes theirs; the previous one gets nothing there | `S:N03` |
| N20 | Two phones with the same account | Only the one that holds the shift rings | `S:N05` |
| N21 | FCM rejects the device | Its row is deleted | `E` `S:N06` |
| N22 | FCM or Google fails for a moment | One retry; the device is kept | `E` |
| N23 | Notifications denied, or only offers blocked | The screen says so and how to allow them | `V:shiftRules` `M:15` |
| N24 | No Firebase in the APK, no internet, or `0016` missing | The screen says that the app must stay open; it retries | `V:offerPush` |
| N25 | Vault secrets missing, `pg_net` failing | Dispatch works as before, without notifications | `S:N07` |
| N26 | Someone calls the Edge Function | `401` without the secret. With a made-up offer id, nothing is sent | `E` |
| N27 | A kitchen, plant, or signed-out user | Cannot register a device; nobody can read them | `S:G13` `S:G14` |
| N28 | The transaction that made the offer fails | Nothing is sent: `pg_net` waits for the commit | `C` |
| N29 | Web app or iPhone | As before, without push | `C` |
| N30 | Silent mode or Do Not Disturb | The phone's rules win: it may only vibrate, or show nothing | `C` |
| N31 | Offer, phone unlocked and in another app | The floating window stays until the offer is opened, swiped away, cancelled, or runs out | `C` `M:16` |
| N32 | Offer, phone locked or screen off | As N02: the app does not open by itself, and the notification stays | `C` `M:16` |
| N33 | Full-screen permission revoked (Google Play, or by hand) | Notification, sound, and vibration as before; the floating window may hide earlier | `C` (`M:16` (e) not reported) |
| N34 | The app is updated | The channel "Ofertas" keeps our chime: it is addressed by name. The earlier channel, by number, is deleted | `C`; file in the APK checked by the workflow; the sound by `M:17`. **The change of channel in an update is not proven** |
| N35 | Power button, or notification panel opened, while it rings | It goes silent and the notification stays. After unlocking, the floating window does not come back (Android behaviour, accepted) | `M:16` |

**Trial 15, on a real phone** (**passed**: the maintainer reported that all 7 cases passed on a POCO with Android 14, 2027-01-01. The floating window hid after about 10 s, while the notification and the sound went on; N31 answers that. Needs `docs/DEPLOY.md`, section 9): turn the shift on and check that the screen says the notices are on. Then request a pickup from the kitchen with the app (a) minimized, (b) locked for 10 minutes, (c) closed from recents less than 3 minutes before, and (d) on screen. In (a), try: tapping it, accepting, letting it run out, cancelling from the kitchen, and a second offer right after declining. Then (e) block "Ofertas" in Android's settings, and (f) sign out and request again: silence.

**Trial 16, floating window** (**passed** except (e), not reported: maintainer, a POCO with Android 14, 2027-01-01; in (d), with the offer arriving while locked, it rang, vibrated, and showed on the lock screen. See also N35): (a) phone unlocked, in another app: the window stays for the whole offer if nobody touches it, and goes away at the deadline; (b) the same, cancelling from the kitchen; (c) tap it: the app opens on the offer; (d) phone locked with the screen off, and again with the lock screen showing: it rings, the app does not open, and the notification stays; (e) turn off full-screen notifications for BioGrid in Android's special app access: it still rings.

**Trial 17, sound of the new channel** (**passed**: maintainer, a POCO with Android 14, 2027-01-01. Our chime sounds, the floating window appears and stays, and "Sonido" shows `offer_chime`. Not reported: whether it was installed over the previous APK or after uninstalling, so the change of channel in an update is not proven): install the new APK, over the previous one if Android allows it, and turn the shift on. Each APK of the workflow may have a different signature; if Android refuses, uninstall first, and then this trial covers the sound but not the change of channel in an update. In Android's settings for BioGrid there is only one "Ofertas", and its sound is not a number. Then request a pickup with the app minimized: our chime sounds.

**Trial 18, update with the fixed signature** (**passed**: maintainer, a POCO with Android 14, 2027-01-02. The second build installed over the first without errors, the session and the permissions were kept, and the offer rang with our chime. Both builds had the same code and version number. Needs the key of `docs/DEPLOY.md`, section 10): (a) uninstall the app, install an APK called `biogrid-test-apk`, sign in, and allow the permissions; (b) run the workflow again and install the new APK without uninstalling: Android accepts it, the session and the permissions are kept, and an offer still rings. This does not prove the change of channel of N34: the APKs with the earlier channel have another signature, so they must be uninstalled, and the channel goes with them.

## 11. Contamination rejection at pickup (`0017`, `ADR-0010`)

`S:` checks here ran first on a local PostgreSQL 17 with PostGIS and imitations of Supabase Auth, Vault, and `pg_net` (2027-01-02: 126 rows, all `PASS`). The maintainer then applied `0017` in `biogrid-dev`, where the 126 rows are `PASS` too (2027-01-02). It was applied in production the same day, without the checks. `L` is a local test with several real sessions, described below.

| # | Scenario | Expected | Verified by |
| --- | --- | --- | --- |
| J01 | Recycler with an accepted pickup rejects it | Asks for a reason (and an optional detail), then to confirm. Request closed, no batch, recycler free | `S:C01` `S:C06` `V:cards` |
| J02 | No reason, or a detail over 140 characters | The app does not let it through; the server answers `22023` | `S:C05` `V:cards` |
| J03 | Kitchen screen after a rejection | "No se recogió: había vidrio. Corrígelo y vuelve a confirmar que está limpio.", plus the detail. The check is off and the level stays | `S:C01` `S:C02` `V:pickupRules` |
| J04 | Kitchen asks again without confirming | Button disabled; the server refuses (`42501`). After confirming, it works | `S:C02` `V:pickupRules` |
| J05 | Kitchen asks at the same instant as the rejection | It waits for the rejection and is refused | `L` |
| J06 | Reject at the same time as the QR, in either order | The first one wins: batch or rejection, never both | `S:C03` `S:C04` `L` |
| J07 | Reject and release at the same time | The first one wins | `S:C03` `L` |
| J08 | Double tap, or reject again after a lost reply | One rejection; the first reason stays; the app says that it was recorded | `S:C03` `V:useRecyclerWork` `L` |
| J09 | Reject when overdue, reopened, collected, or someone else's | `not_active`; "No se registró el rechazo" | `S:C03` `S:C04` `V:useRecyclerWork` |
| J10 | Reject off shift, with a kept pickup | Works, like the QR | `S:C08` |
| J11 | Offline, nothing sent | "No hay conexión"; the pickup, reason, and detail stay on screen | `V:recyclerApi` `V:useRecyclerWork` |
| J12 | Kitchen, plant, or user without a profile calls it | `42501` | `S:G15` |
| J13 | Writing the columns by hand, or a rejection without a reason | No privilege for clients; `23514` for anyone else | `S:C07` `S:G16` |
| J14 | Another recycler reads the rejection | 0 rows | `S:C02` |
| J15 | App version from before `0017` | Keeps working, without the button; the kitchen sees the earlier generic text | `C` |
| J16 | New app version without `0017` in the database | **The kitchen screen cannot load its bins.** Apply `0017` before merging | `C` |

**Local concurrency test (`L`, 2027-01-02).** Two sessions, the first one holding its transaction open for 1.5 s: rejection against request, QR, another rejection, and release; QR against rejection and request. With the earlier `bin_ready_for_request()` of `0006`, the first case did create a request for an unconfirmed bin; with `0017` it is refused. Then 24 sessions for 40 s over 8 bins and 6 recyclers (48,743 actions: confirm, ask, cancel, accept, decline, reject, release, QR, sweep, and deadlines): no deadlock, no rejected request with a batch, no collected request without one, no recycler with two pickups, and no request for an unconfirmed bin.

**Trial 19, in `biogrid-dev`** (**passed**: maintainer, 2027-01-02, on a phone with the APK of the branch and on the web): (a) accept a pickup, reject it with "Vidrio" and a detail, and check the message on the kitchen screen; (b) the button to ask is disabled until the bin is confirmed again, and then the request works; (c) "Volver" in both steps leaves the pickup as it was; (d) on a phone, the form is readable and the keyboard does not hide "Continuar".

## 12. Unattended pickups (`0018`, `ADR-0011`)

`S:` checks here ran in `biogrid-dev` (maintainer, 2027-01-02: 136 rows, all `PASS`) and before that on a local PostgreSQL 17 with PostGIS and imitations of Supabase Auth, Vault, and `pg_net`. `0018` is also applied in production, without the checks. `L` is a local test with several real sessions, described below. "Listed" means on the plant screen.

| # | Scenario | Expected | Verified by |
| --- | --- | --- | --- |
| X01 | Nobody on shift, or nobody near with a recent location | Expired at once; listed with the kitchen, bin, time, and 1 attempt | `S:U01` `S:D13` |
| X02 | Every recycler declines, or nobody answers | Listed only after the last one | `S:U02` `L` |
| X03 | Everyone busy | Not listed while waiting; listed after 10 minutes | `S:U02` |
| X04 | Accepted, then released or overdue, and nobody else | Listed when the new search ends | `S:U02` |
| X05 | 5 offers in the round | Listed, even if another recycler is free | `S:U03` |
| X06 | Kitchen screen of an expired request | "Nadie pudo recoger el pedido de las HH:MM. El equipo puede verlo. Puedes volver a pedir." | `V:pickupRules` `V:BinCard` |
| X07 | "Volver a pedir" | Needs 80-90 % and clean, like any request | `V:BinCard` `S:R05` |
| X08 | The kitchen asks again | Leaves the list; if nobody takes it, it comes back with one more attempt | `S:U04` `L` |
| X09 | Collected | Leaves the list; the count starts again | `S:U04` |
| X10 | Emptied by hand: the kitchen marks "Vacío" | Leaves the list and does not come back when it fills up; another level does not remove it | `S:U05` |
| X11 | A later request is cancelled, or rejected for contamination | Leaves the list. A cancellation keeps the count; a rejection restarts it | `S:U06` |
| X12 | Two requests almost at once; the one being searched has the earlier time | Not listed | `S:U07` `L` |
| X13 | Kitchen, recycler, distributor, admin, or a user without a profile asks for the list | `42501` | `S:G17` |
| X14 | The plant reads the tables directly | 0 rows, as before | `S:U08` |
| X15 | The list cannot load | Its own message, never "No hay recogidas"; weighing still works | `V:unattended` `C` |
| X16 | Kitchen and recyclers close the app during a search | The plant screen runs the sweep, so the case is closed and listed | `C` |
| X17 | "Vacío" and a request within milliseconds, from two devices | The case can stay listed until the next request or "Vacío". Known limit | `L` |
| X18 | New app version without `0018` in the database | The list shows an error and the kitchen text is not true. Apply `0018` in a database before an app that uses it | `C` |

**Local concurrency test (`L`, 2027-01-02).** With two sessions: two requests where the older transaction waits for the newer one, a last decline while the plant reads, two sweeps with a new request, and a new request while the plant reads. The plant saw each change only after its commit. Then 24 sessions for 30 s over 8 bins and 6 recyclers (44,683 transactions, no failures or deadlocks), with 3,448 readings of the list, 415 of them not empty: none listed a bin with an active request. Each reading was compared with the order of the event log in the same snapshot; 7 readings differed, all of one case, which is X17.

**Trial 20, in `biogrid-dev`** (**passed**: maintainer, 2027-01-02, on a phone with the APK of the branch): (a) with no recycler on shift, ask for a pickup: the kitchen reads the message, and within 15 seconds the plant lists it with 1 attempt; (b) "Volver a pedir": 2 attempts; (c) turn a shift on and ask again: it leaves the list, and it does not come back after the QR collection; (d) repeat (a) and mark "Vacío": it leaves the list; (e) on a phone, both screens are readable.

## 13. Weak signal (`0019`, `ADR-0012`)

`S:` checks here ran on a local PostgreSQL 17 with PostGIS and imitations of Supabase Auth, Vault, and `pg_net` (2027-01-02: 144 rows, all `PASS`). **`0019` is not applied in `biogrid-dev`.** `L` is a local test with several sessions, and `E` is the app's own queue against that database through PostgREST, with a proxy that fails on purpose; both are described below.

| # | Scenario | Expected | Verified by |
| --- | --- | --- | --- |
| Y01 | Level and confirmation changed several times without signal | Shown as chosen and "Pendiente de enviar"; only the last state is sent | `V:outbox` `V:BinCard` `E` |
| Y02 | The signal returns, or the app is shown again | Sent by itself; also every 15 seconds while something waits | `V:useOutbox` |
| Y03 | The reply to a bin change is lost | Sent again with the same id: saved once, one event | `S:F01` `V:outbox` `E` |
| Y04 | Another change after a lost reply | Both applied in order | `V:outbox` `E` |
| Y05 | The same change arrives twice at once | Saved once | `L` `E` |
| Y06 | Another device or an earlier app version changed the bin | Not applied: "hay un cambio más nuevo" | `S:F02` `L` |
| Y07 | The bin was asked for meanwhile | Not applied: "ya tenía una solicitud en curso" | `S:F03` `L` |
| Y08 | The bin was collected or rejected meanwhile | Not applied, with that reason; the newer state stays | `S:F03` `L` `E` |
| Y09 | A request made meanwhile ended without a recycler | Not applied, although the bin row is the same | `S:F03` |
| Y10 | QR scanned without signal | "Código guardado, pendiente de enviar", with the time limit; it can no longer be released or rejected | `V:outbox` (components) `C` |
| Y11 | The reply to a QR is lost, or it is sent twice | "Recolección registrada", one batch | `S:F04` `L` `E` |
| Y12 | The QR arrives after the deadline, before or after the sweep | Refused with a clear message; no batch | `S:F05` `L` `E` |
| Y13 | Wrong QR queued | Refused on arrival; the pickup stays and can be scanned again | `S:F04` `E` |
| Y14 | An old QR repeats when the same recycler has a later pickup of that bin | The later pickup is not touched | `S:F06` |
| Y15 | Ask, cancel, answer, release, reject, or weigh without network | Nothing is sent or kept: "No se envió" | `V:kitchenApi` `V:recyclerApi` `V:plantApi` |
| Y16 | The same with a lost reply | "no se envió o no pudimos confirmarlo"; the message goes away if the list shows that it arrived | `V:kitchenApi` `C` |
| Y17 | Ask for a pickup with changes of that bin pending | The button waits and says why | `V:BinCard` |
| Y18 | The app is closed with something pending | Still there; sent after opening it with signal | `V:outbox` `E` |
| Y19 | The app is opened without signal | Profile message with the pending count; tries again by itself | `V:AuthProvider` `V:RouteGuard` `C` |
| Y20 | Sign out with something pending | Asks first; the queue stays for that user only | `V:outbox` `C` |
| Y21 | The session expired | Kept; asks to sign in again | `V:sendOutcome` `V:outbox` `E` |
| Y22 | Two tabs of the same user | They share the list; a late refusal of something already settled is ignored | `V:outbox` |
| Y23 | The device cannot store the list | Works, and says not to close the app | `V:outbox` |
| Y24 | Roles and other kitchens | `42501` | `S:G19` `S:G20` |
| Y25 | New app version without `0019` in the database | Everything stays pending. Apply `0019` in a database before an app that uses it | `C` |

**Local concurrency test (`L`, 2027-01-02).** Two sessions, the first one holding its transaction open for 1 s: a late change against a request, in both orders; the same change twice; two devices with the same base; the same QR twice; a QR against a late change, the sweep, and a release. The second one always waited and then saw the result of the first. Then 24 sessions for 30 s over 8 bins (62,349 transactions, no failures or deadlocks): of 25,039 bin changes sent, 2,936 were saved, none twice, none over a version that its sender had not seen, and none with an active request; 857 collected requests gave 857 batches, although `collected` was answered 7,903 times.

**Queue test with faults (`E`, 2027-01-02).** The app's queue and API files, `supabase-js`, and PostgREST 12, with a proxy that cuts the request, loses the reply, sends it twice, or answers 503. 9 scenarios pass, one of them with 200 random steps while another device changes the bin: no change was written twice. The screens were not part of it.

**Trial 21, in `biogrid-dev`** (**not done**; needs `0019` there). On a phone, with airplane mode as "no signal": (a) kitchen: without signal choose 80-90 % and confirm clean; it says "Pendiente de enviar" and the pickup cannot be asked for; close the app, turn the signal on and open it: it is sent by itself and the pickup can be asked for; (b) without signal change the level, and from another device ask for a pickup of that bin; turn the signal on: it says that it was not applied, and why; (c) recycler: accept a pickup, scan the QR without signal: "pendiente de enviar"; turn the signal on: "Recolección registrada", and the plant sees one batch; (d) repeat (c), but before turning the signal on set `pickup_deadline = now()` for that request in the SQL Editor: the code is refused with a clear message; (e) without signal, answer an offer, reject a pickup, and weigh a batch: each one says that it was not sent; (f) sign out with something pending: it warns; sign in again with the same account: it is sent.
