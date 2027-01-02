# ADR-0012: Queue for Weak Signal

- **Status:** Proposed
- **Date:** 2027-01-02
- **Extends:** [ADR-0001](ADR-0001-mvp-technology-stack.md) (offline retry queue), [ADR-0003](ADR-0003-dispatch-queue-and-pickup-deadline.md) (pickup deadline)

## Context

Kitchens and recyclers can have weak or intermittent data (`GAP-008`). Until now, a change without signal was lost with an error message. Two problems also made it unsafe to send something later or twice:

- A bin was saved with a direct `UPDATE`: the last one to arrive won, even over a newer change or a collection. A pickup request does not change the bin row, so checking the row alone is not enough.
- `create_batch_from_qr()` looks for any accepted pickup of that bin. Repeating a recorded code gave an error, and an old code could have collected a **later** pickup of the same bin without anybody going there.

## Decision

Made by the maintainer: items 1 to 6. The rest are agent choices to confirm.

1. **Queued and sent by themselves:** fill level, clean confirmation, and the QR code of a pickup. The screen shows what is "Pendiente de enviar", and what failed with its reason, until the user reads it.
2. **Never queued:** asking for a pickup, cancelling it, answering offers, releasing, rejecting, and weighing. They say that nothing was sent.
3. **A late send never replaces something newer.** `save_bin_state()` (`0019`) receives the version of the bin and the last request that the kitchen saw. If either changed, it writes nothing and says why: request in progress, collected, rejected, or changed.
4. **Repeating a QR code succeeds, with one batch.** `collect_pickup()` (`0019`) receives the pickup that the code was scanned for.
5. **The server decides deadlines by the time of arrival.** A late code is refused with a clear message, even if it was scanned in time.
6. **One queue per user**, in `localStorage`. It survives closing the app and holds no coordinates. Signing out with something pending asks first.
7. **Signing out keeps the queue** on that device. It is sent when the same user signs in there again, and never with another user's session.
8. **"Newer" means that the version changed**, not a comparison of clocks: device clocks can be wrong. It is strict: a change that the kitchen had not seen always wins.
9. **Several changes of a bin become one**, except one that may have arrived already: it is sent again with the same id, and the next one continues from its result.
10. **Only a clear refusal ends a send.** No reply in 20 seconds, an expired session, or a server error keep it. It tries again when the network returns, when the app is shown, and every 15 seconds.
11. **Asking for a pickup waits for the bin's pending changes**, because the server checks the bin it knows.
12. **Honest text for a lost reply.** When the device knows that it has no network, the app says "No se envió". When the request left and no reply came, it says "no se envió o no pudimos confirmarlo": it may have arrived.

## Alternatives Considered

- **No migration, comparing `updated_at` in the `UPDATE`:** it cannot see a request made meanwhile, in the same step.
- **Comparing the time of the tap with the time on the server:** wrong device clocks would decide who wins.
- **Changing `create_batch_from_qr()`:** earlier app versions call it without the pickup. `collect_pickup()` calls it inside, so the rules stay in one place.
- **Background Sync of the service worker:** not on iPhone or in the Android app, and it would need the session outside the app.
- **IndexedDB or a library:** the list has a few small entries; `localStorage` writes before the send leaves.
- **Accepting a late code that was scanned in time:** the device clock would decide, and another recycler may already be on the way.

## Consequences

- **Apply `0019` before merging.** Every push to `main` deploys. Without it, this app version keeps every bin change and QR code as pending.
- Earlier app versions keep working, and their changes count as newer.
- **A recycler can hold a bin whose code arrived too late.** The message asks them to tell the team; there is no screen for it.
- **It sends only with the app open**, on the user's own screen. The Android location service does not send the queue.
- **Opening the app without signal** shows "No pudimos cargar tu perfil" with the number of pending sends, and tries again by itself. New changes cannot be made until the profile loads.
- Deleting the browser's data or uninstalling the app loses the queue. If the device cannot store it, the app says not to close it.
- On a shared device, the text of a pending QR code and the bin's name stay in `localStorage` until they are sent.
- The times in `events` are those of arrival, so response times (`GAP-024`) include the delay.
- **Checked locally** (`docs/TEST-MATRIX.md`, section 13). Not applied in `biogrid-dev`, and not tried in a browser or on a phone.
