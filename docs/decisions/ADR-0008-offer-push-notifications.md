# ADR-0008: Push Notifications of Offers With FCM

- **Status:** Accepted (by the maintainer on 2027-01-01, after trials 15 to 17)
- **Date:** 2027-01-01
- **Implements:** [ADR-0005](ADR-0005-native-android-app-capacitor.md), part 3
- **Amends:** [ADR-0003](ADR-0003-dispatch-queue-and-pickup-deadline.md) (an offer lasts 60 s, not 30 s)

## Context

With the Android app minimized or the phone locked, a recycler stays eligible (`ADR-0007`) but does not notice an offer: Android stops the web view, and with it the alert. The maintainer asked for a notification that sounds and vibrates without JavaScript, opens the offer, disappears when the offer is over, and carries no address, name, or coordinate; sent by one Supabase Edge Function in a single file; with no credential, shared secret, or project URL in the repository.

Related gaps: `GAP-021`, `GAP-025`. Scenarios, written first: `docs/TEST-MATRIX.md`, section 10.

## Decision

1. **Data messages, handled by our own native code.** `OfferMessagingService` receives the message and shows the notification, also when the app is not running. The message holds only the event, the offer id, and the seconds left; the text is in the app.
2. **The notification repeats** our offer chime and a vibration every 3 s until it is opened, swiped away, or removed. It removes itself when the offer runs out, without any message. An offer closed earlier (answered, cancelled, shift ended) sends a second message that removes it.
3. **The database starts the sending (`0016`).** A trigger on `pickup_offers` queues a `pg_net` request, which leaves only after the commit. It sends just the offer id. The function's URL and the shared secret are read from **Supabase Vault**. Without them, without a registered device, or with any error, nothing is sent and dispatch goes on as before.
4. **The Edge Function `offer-push`** checks the shared secret, asks the database what to do now (open or closed, seconds left, devices), and calls FCM HTTP v1. Asking again means that a late call never announces an offer that is over. It has no dependencies, so it can be pasted in the dashboard.
5. **Firebase installation IDs, not registration tokens.** Firebase deprecated `getToken()` and `deleteToken()` in favour of `register()`, `unregister()`, and the `fid` target. The ID is what this document calls the device.
6. **A device belongs to one login session.** `push_devices` has one row per session, with a foreign key to `auth.sessions` that deletes it when the session is deleted, so signing out removes it even if the app does nothing. The app also unregisters the phone from FCM. A device that FCM rejects is deleted. No client can read the table. Only the session that holds the shift is notified.
7. **No double alert.** With the app on screen, only the in-app alert sounds. An offer that arrives while the app is hidden sounds only through the notification, if the phone is registered.
8. **Priorities.** High for an offer. Normal for a closure: Firebase lowers the priority of apps whose high-priority messages show nothing. If Android delays a closure, the notification still ends at the deadline.
9. **An offer lasts 60 s.** Sending, unlocking, and opening the app use up part of it.
10. **The floating window stays on screen while the phone is in use** (added after trial 15, where it hid after about 10 s). If the screen is on and the phone is unlocked when the offer arrives, the notification carries a full-screen intent (`USE_FULL_SCREEN_INTENT`), which Android then shows as a persistent floating window. It goes away with the notification. **Never with the phone locked or its screen off:** there Android would open the activity behind the lock, and opening it removes the notification.

## Alternatives Considered

- **Notification messages, drawn by Google's code:** simpler, but they cannot repeat the sound, remove themselves at the deadline, or stay quiet while the app is open.
- **`@capacitor/push-notifications`:** it hands data messages to JavaScript, which is stopped when they matter.
- **A Database Webhook from the dashboard:** the same mechanism, but configured by hand, without the filter for devices, and with the secret stored in the trigger's definition.
- **Calling FCM from the database:** it would need the service account there, and signing with it.
- **A full-screen alert over the lock screen, as in calls:** it would open the app behind the lock and remove the notification. The permission is used only as in decision 10.
- **`AndroidConfigV2`:** newer, and meant for a future version of the API. The current fields do what we need.

## Consequences

- **"App closed" is limited by the location, not by FCM.** Closing the app from recents stops sharing the location (`ADR-0007`), and after 3 minutes dispatch skips that recycler. So a closed app gets offers for at most 3 minutes. Minimized or locked, for the whole shift.
- After *Force stop*, Android delivers nothing until the app is opened. Some makers treat closing from recents that way.
- A request refused by five recyclers in silence now takes 5 minutes to run out instead of 2.5.
- Google receives the installation ID, a random offer id, and the time of each offer. The Android privacy text says that Google delivers the notices. The signed consent of `GAP-021` must say it too.
- `google-services.json` is not in the repository, but its values are inside every APK, and the test APK can be downloaded by anyone signed in to GitHub. They identify the project and do not allow sending. The **service account** does, and exists only in the Edge Function's secrets.
- The shared secret also passes through `pg_net`'s queue table, readable only inside the database.
- The sound belongs to a notification channel, which Android freezes once created: changing it later needs a new channel id. The sound is addressed **by name** (`/raw/offer_chime`), not by its resource number: the first channel (`offers`) used the number, which can change between builds, so an update of the app could have left it without sound. `offers_2` replaces it and deletes the old one; `res/raw/keep.xml` keeps the file in the APK, and the workflow checks that it is there. Settings that a person had changed on the old channel are lost.
- The power button and opening the notification panel silence an offer that is ringing, and the floating window does not come back after unlocking. This is how Android works, and we accept it: the notification stays.
- If Firebase changes the installation ID while the app is closed, offers do not ring until the app is opened.
- The web app and iPhones get no push notifications.
- **Google Play revokes `USE_FULL_SCREEN_INTENT`** on installation for apps that are not for calls or alarms, and the person can also turn it off. Nothing else depends on it: the notification, sound, and vibration stay as in trial 15, and the floating window is no longer guaranteed to last. At worst it hides after about 10 s, as in that trial; Android's documentation says that it lasts 60 s without the permission, which we have not tried. The test APK does not come from Google Play. Source, read on 2027-01-01: [full-screen intent limits](https://source.android.com/docs/core/permissions/fsi-limits).
- **Tried on a phone:** trial 15 passed (maintainer, 2027-01-01, a POCO with Android 14). Decision 10 came later and passed trial 16 on the same phone and day, except without the full-screen permission, which was not reported. The channel `offers_2` came after both and passed trial 17: our chime sounds, and Android shows it as `offer_chime`. **Not proven:** the change of channel when updating over an earlier version, because it was not reported whether the APK was installed over the previous one.
