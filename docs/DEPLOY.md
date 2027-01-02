# DEPLOY.md — Publishing the App on Cloudflare Workers

The app in `app/` is published as **static assets on Cloudflare Workers**, built from GitHub by Workers Builds ([ADR-0004](decisions/ADR-0004-frontend-hosting-cloudflare-workers.md)). There is no Worker script: Cloudflare only serves files, and the browser talks to Supabase directly.

> **Status (2026-12-28):** deployed against `biogrid-dev` and installed on a real Android phone (confirmed by the maintainer). The address is not written in this repository. The steps below were checked against Cloudflare's documentation on 2026-12-23, not in the dashboard, where names may differ slightly.

**The deployment uses `biogrid-dev`, with fake data only.** Do not point it at production.

---

## 1. What the repository already sets

| File | Purpose |
| --- | --- |
| `app/wrangler.jsonc` | Worker name `biogrid`, files from `./dist`, and `index.html` for client routes such as `/cocina`. No keys, URLs, or account ids. |
| `app/.nvmrc` | Node.js version for the build (`24.22.1`, preinstalled in Cloudflare's build image). |
| `app/package.json` (`packageManager`) | npm version. The image's default is older than the one that wrote `package-lock.json`. |
| `app/public/_headers` | Security headers (section 5). |

## 2. Before you start (maintainer)

1. Create a Cloudflare account and turn on two-factor authentication. The free plan is enough: requests to static assets are free, and builds have 3,000 minutes per month.
2. In Supabase, open **`biogrid-dev`** and find its project URL and its anon (publishable) key. **Never use the `service_role` or secret key**: everything named `VITE_*` ends up in the public JavaScript.
3. Check that the passwords of the `*.dev@example.invalid` users are strong. The address will be public, and anyone can open the login page.

## 3. Create the project

1. In the Cloudflare dashboard, open **Workers & Pages** and select **Create application**.
2. Select **GitHub** and authorize the *Cloudflare Workers & Pages* app. Under repository access choose **Only select repositories** and pick only `biogrid`.
3. Select the repository and fill in the settings **before** the first deployment:

| Setting | Value |
| --- | --- |
| Worker (project) name | `biogrid` — must match `name` in `app/wrangler.jsonc`, or the build fails |
| Production branch | `main` |
| Root directory | `app` |
| Build command | `npm run build` |
| Deploy command | `npx --yes wrangler@4.177.0 deploy` |
| Preview builds (other branches) | Off |
| API token | Let Cloudflare create it |

4. Add these **build variables** (*Build variables and secrets*, not the runtime *Variables and Secrets*):

| Name | Value |
| --- | --- |
| `VITE_SUPABASE_URL` | Project URL of `biogrid-dev` (typed in the dashboard only) |
| `VITE_SUPABASE_ANON_KEY` | Anon (publishable) key of `biogrid-dev` (typed in the dashboard only) |

   Add no other variable from `app/.env.example`: the rest are for local development.

5. Select **Save and Deploy**. Cloudflare installs the dependencies by itself, then runs the build and deploy commands in `app/`.

Notes:

- The Wrangler version is pinned in the deploy command because Wrangler is not a dependency of the app. To update it, change the command here and in the dashboard.
- If the variables were missing, the app opens but says it is not configured. Add them under **Settings > Build** and retry the build: they are written into the files at build time.
- Optional: under **Settings > Build > Build watch paths**, include only `app/*` so changes to documentation do not deploy.

## 4. Check the deployment

1. Open the `workers.dev` address over HTTPS. `/conexion` must show both variables as configured and the server as reachable.
2. Sign in as each role and reload `/cocina`, `/recicladora`, and `/planta`. Each must stay on its screen.
3. On a phone, install the app, turn the shift on, and scan a QR code (`docs/TEST-MATRIX.md`, section 6, trials 4 and 9).

**Real GPS on phones.** A published build has no fake location: it uses the phone's GPS. The fake bins are near 0,0 and dispatch looks within 5 km, so **a real phone receives no offers** until a test bin is near it. In the SQL Editor of `biogrid-dev`, move a fake bin to a public place close to the trial:

```sql
-- biogrid-dev only. Never commit the coordinates you type here.
UPDATE public.bins
SET location = extensions.ST_GeogFromText('SRID=4326;POINT(<longitude> <latitude>)')
WHERE qr_code = 'FAKE-BIOGRID-BIN-001';
```

While on shift, the phone's real position is stored in `biogrid-dev`. Tell the person testing, and turn the shift off at the end: that deletes it.

## 5. Updates and headers

**Every push to `main` deploys.** Database migrations are not part of it: apply them first when the app needs them.

**How an open app updates.** It looks for a new version when opened, when shown again, and every 30 minutes, and then shows "Hay una versión nueva de la app" with an **Actualizar** button. It never reloads by itself, so an open offer or a typed weight is not lost. Until then it keeps its own complete copy of the old version, including the QR reader. Closing every window of the app also updates it.

**Headers (`app/public/_headers`):**

- Camera and location are allowed only for the app itself; microphone, payment, and USB are off.
- The Content Security Policy allows connections only to the app and `*.supabase.co` (HTTPS and WebSocket for Realtime). A new external service, such as map tiles or a custom Supabase domain, must be added there or the browser blocks it.
- `/assets/*` keeps Cloudflare's default `Cache-Control` (always revalidate). Do not add a long cache: a missing file is answered with `index.html`, and a browser would keep that wrong answer.
- Devices that already have the app keep the headers saved with their copy until `index.html` changes, which happens whenever the app code changes. A commit that changes only `_headers` does not reach them.

## 6. Rolling back and moving to production

- **Roll back:** in the Worker's **Deployments** tab, return to an earlier version, or revert the commit on `main`. Open apps are offered the older version like any other update.
- **Production:** not decided yet. Changing the two build variables and rebuilding is enough technically, but `biogrid-dev` and production should not share one address. Decide this in a new ADR before real users.

## 7. How this was tested (2026-12-23, last three rows 2026-12-28)

| Check | Result |
| --- | --- |
| Clean copy, Node 24.22.1 on Windows, npm 11.20.0: `npm ci && npm run build` | Pass |
| Same Node version on Linux (Ubuntu in WSL, dependencies downloaded from Windows): `npm run build` | Pass |
| `wrangler deploy --dry-run` (4.177.0, no account) | Pass |
| Headless Chrome against Cloudflare's local simulator (`wrangler dev`), fake Supabase answers: routes after reload with and without the service worker, headers, location, simulated camera, and an update from one version to the next | 21 of 21 pass |
| Real Cloudflare deployment against `biogrid-dev` | Works (maintainer) |
| Real Android phone, installed app: GPS location, offer arrival, QR scan with the camera, "Recogida" on the kitchen screen | Pass (maintainer) |
| iPhone and Safari | **Not tested** |

## 8. Android test APK

The Android app ([ADR-0005](decisions/ADR-0005-native-android-app-capacitor.md)) is compiled by the **Android test APK** workflow (`.github/workflows/android-apk.yml`). It does not affect the Cloudflare deployment. The first APK was compiled on 2026-12-28 and tried on a phone the same day (`docs/TEST-MATRIX.md`, section 6, trial 10).

It also needs the Actions **secret** `GOOGLE_SERVICES_JSON` (section 9.5).

**Once** (done on 2026-12-28): in GitHub, open **Settings > Secrets and variables > Actions > Variables** and add these two *repository variables*, with the values of `biogrid-dev`:

| Name | Value |
| --- | --- |
| `VITE_SUPABASE_URL` | Project URL of `biogrid-dev` |
| `VITE_SUPABASE_ANON_KEY` | Anon (publishable) key of `biogrid-dev`. **Never** the `service_role` or secret key |

Without them the workflow fails and names what is missing. It also refuses a secret key; if one was entered, rotate it, because the log shows it. **The repository is public:** anyone signed in to GitHub can read the logs and download the APK.

**Build:** it runs on every push to `main` that changes `app/`, or by hand in **Actions > Android test APK > Run workflow** (any branch). It also runs the unit tests of the native code.

**Install:**

1. Open the finished run and download the `biogrid-test-apk` artifact (a zip with `app-debug.apk`). It is kept for 30 days.
2. Open the APK on the phone and allow installing from that source.
3. A new APK may be signed with a different debug key. If Android refuses to update, uninstall the app first and sign in again.

**Database:** the version with the native location service needs `0015` in the database it points to; without it, no location is sent. It is applied in `biogrid-dev` (2026-12-29) and **pending in production**.

The app does not update itself. It uses the phone's real GPS, so a fake bin must be near the phone (section 4). Trials: `docs/TEST-MATRIX.md`, section 6, trials 10 and 12, and section 10.

## 9. Notifications of offers (Firebase and Supabase)

What the maintainer does by hand ([ADR-0008](decisions/ADR-0008-offer-push-notifications.md)). Do it in **`biogrid-dev`** first. The steps follow the documentation read on 2027-01-01, not the dashboards, where names may differ slightly.

**Two values are secret: the service account file and the shared secret.** Type or paste them only in the dashboards named here. Never in a chat (also not with an AI assistant), an issue, a commit, or the SQL Editor, which keeps a history.

### 9.1 Firebase: an account that can only send messages

1. In the [Firebase console](https://console.firebase.google.com/), open the project, then **Project settings > Cloud Messaging**. *Firebase Cloud Messaging API (V1)* must say **Enabled**; if not, enable it from its menu.
2. Open the same project in the [Google Cloud console](https://console.cloud.google.com/), then **IAM & Admin > Service Accounts > Create service account**. Name: `offer-push`.
3. Give it one role: **Firebase Cloud Messaging API Admin**. Do not use the account under *Project settings > Service accounts* in Firebase: it can manage the whole project.
4. Open the new account, then **Keys > Add key > Create new key > JSON**. A file is downloaded. Keep it outside the repository folder; step 9.4 deletes it.

### 9.2 Supabase: database and function

1. **SQL Editor:** run `supabase/migrations/0016_offer_push.sql` in full, then `supabase/tests/run_all_checks.sql`. Expect **116 rows, all `PASS`**. Stop here if any fails.
2. **Edge Functions > Deploy a new function > Via Editor.** Name it exactly `offer-push`. Replace the sample code with the whole file `supabase/functions/offer-push/index.ts` and deploy.
3. In the function's settings, turn **Verify JWT off** and save. The database has no login session, so the function checks the shared secret instead. **Check this switch again after every new deployment.**

### 9.3 Supabase: the secrets

1. Create the shared secret on your computer. In PowerShell (Windows PowerShell 5.1 or PowerShell 7), this copies it without showing it:

   ```powershell
   $bytes = New-Object byte[] 32
   [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
   -join ($bytes | ForEach-Object { $_.ToString('x2') }) | Set-Clipboard
   ```

2. **Edge Functions > Secrets**, add:

   | Name | Value |
   | --- | --- |
   | `PUSH_SHARED_SECRET` | The shared secret (paste) |
   | `FCM_SERVICE_ACCOUNT` | The whole content of the JSON file, from `{` to `}` |

3. **Integrations > Vault > Add new secret**, twice (enable Vault first if asked):

   | Name | Value |
   | --- | --- |
   | `offer_push_secret` | The **same** shared secret, without spaces or line breaks |
   | `offer_push_url` | The function's address, shown on its page: `https://<project>.supabase.co/functions/v1/offer-push` |

If you copy something else in between and lose the shared secret, create a new one and set it in both places.

### 9.4 Clean up

Delete the JSON file, also from the recycle bin, and copy any other text to empty the clipboard. If the file is ever lost or shared, delete that key in Google Cloud (**Keys**) and create another.

### 9.5 The APK

1. The Actions secret `GOOGLE_SERVICES_JSON` holds the content of `google-services.json` (done on 2027-01-01). The workflow writes the file, checks that it is for `com.gridmakers.biogrid`, and fails if it is missing or if it is the service account by mistake.
2. Build and install as in section 8.

The values of `google-services.json` are inside every APK, by design, and the test APK is public. They do not allow sending messages. Recommended: in Google Cloud, **APIs & Services > Credentials**, limit that Android API key to *Firebase Installations API* and *FCM Registration API*.

### 9.6 Check it

1. Turn the shift on. The screen must say "Te avisaremos de las ofertas también con la app minimizada o el teléfono bloqueado".
2. Minimize the app and request a pickup from the kitchen, with a bin near the phone (section 4). Then follow trials 15 and 16 in `docs/TEST-MATRIX.md`, section 10.

If nothing rings, look at the answers that the database got (they hold no secrets):

```sql
SELECT created, status_code, content, error_msg
FROM net._http_response ORDER BY id DESC LIMIT 5;
```

| What you see | Meaning |
| --- | --- |
| No rows | No phone registered, or a Vault secret is missing, misspelled, or not `https://` |
| `401` with `unauthorized` | The two copies of the shared secret differ |
| `401` with anything else | *Verify JWT* is still on |
| `404` | Wrong `offer_push_url` |
| `500` `not_configured` | A secret of the function is missing, or the JSON is not complete |
| `502` `database` | The function cannot use the database; see its logs |
| `200` with `"failed":1` | Firebase refused it; the function's logs give the code. `403`: role or API of step 9.1 |
| `200` with `"rejected":1` | That phone was no longer registered and was deleted. Open the app again |
| `200` with all at 0 | The offer was for a session that does not hold the shift |
| `200` with `"sent":1` | Firebase took it: look at the phone's settings (notifications, silent mode, battery) |

Do not read `net.http_request_queue`: it holds the shared secret.

**To stop all notifications at once,** delete `offer_push_url` in Vault. Dispatch goes on as before. **To change the shared secret,** set the new one in both places; meanwhile offers only ring in the open app.

**Production:** repeat 9.2 and 9.3 there, after `0015`, with a new shared secret. Use a separate Firebase project (to decide before real users).

## 10. Sources (Cloudflare documentation, read on 2026-12-23; Capacitor documentation, [capacitorjs.com/docs](https://capacitorjs.com/docs/getting-started), read on 2026-12-28)

- [Workers Builds](https://developers.cloudflare.com/workers/ci-cd/builds/), [configuration](https://developers.cloudflare.com/workers/ci-cd/builds/configuration/), [build image](https://developers.cloudflare.com/workers/ci-cd/builds/build-image/), [branches](https://developers.cloudflare.com/workers/ci-cd/builds/build-branches/), [watch paths](https://developers.cloudflare.com/workers/ci-cd/builds/build-watch-paths/), [limits](https://developers.cloudflare.com/workers/ci-cd/builds/limits-and-pricing/)
- [Single-page applications](https://developers.cloudflare.com/workers/static-assets/routing/single-page-application/), [headers](https://developers.cloudflare.com/workers/static-assets/headers/), [billing](https://developers.cloudflare.com/workers/static-assets/billing-and-limitations/)
- Supabase (read on 2027-01-01): [functions from the dashboard](https://supabase.com/docs/guides/functions/quickstart-dashboard), [function secrets](https://supabase.com/docs/guides/functions/secrets), [Vault](https://supabase.com/docs/guides/database/vault), [pg_net](https://supabase.com/docs/guides/database/extensions/pg_net)
- Firebase (read on 2027-01-01): [registrations and installation IDs](https://firebase.google.com/docs/cloud-messaging/manage-tokens), [message priority](https://firebase.google.com/docs/cloud-messaging/android-message-priority), [HTTP v1 messages](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages), [error codes](https://firebase.google.com/docs/reference/fcm/rest/v1/ErrorCode)
