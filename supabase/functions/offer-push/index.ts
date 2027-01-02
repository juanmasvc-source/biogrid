/**
 * Edge Function `offer-push` (ADR-0008): tells a recycler's phone that an offer
 * opened or closed, through Firebase Cloud Messaging (HTTP v1).
 *
 * One file without imports, so that it can be pasted in the Supabase dashboard.
 * Turn OFF "Verify JWT": the database calls it with a shared secret (0016).
 *
 * Secrets, set in the dashboard and never written here (docs/DEPLOY.md):
 *   PUSH_SHARED_SECRET    same value as the Vault secret `offer_push_secret`
 *   FCM_SERVICE_ACCOUNT   the whole JSON of the Firebase service account
 * Supabase adds SUPABASE_URL and its server key by itself.
 *
 * Never log or answer with a secret, a device, or the text of an error from
 * Google or the database: only counts and codes.
 */

type Env = (name: string) => string | undefined;

interface Target {
  installation_id: string;
  /** 0: the offer is over, so the notification must go away. */
  seconds_left: number;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

type Outcome = 'sent' | 'rejected' | 'failed';

const TIMEOUT_MS = 5_000;
const RETRY_MS = 1_000;
const MIN_SECRET_LENGTH = 32;
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const TOKEN_URL = 'https://oauth2.googleapis.com/token';
const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';

/** Lasts an hour, so it is kept while this instance lives. */
let google: { token: string; expiresAt: number } | null = null;

const answer = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });

/** Compares digests, so the time taken says nothing about the secret. */
async function sameSecret(given: string, expected: string): Promise<boolean> {
  const digest = async (text: string) =>
    new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)));
  const [a, b] = await Promise.all([digest(given), digest(expected)]);
  return a.reduce((difference, byte, i) => difference | (byte ^ b[i]), 0) === 0;
}

const post = (url: string, headers: Record<string, string>, body: string) =>
  fetch(url, {
    method: 'POST',
    headers,
    body,
    // A credential must never follow a redirect to another address.
    redirect: 'error',
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });

/** The new kind of server key, or the older `service_role` one. */
function serverKey(env: Env): string | undefined {
  try {
    const key = JSON.parse(env('SUPABASE_SECRET_KEYS') ?? '{}').default;
    if (typeof key === 'string' && key) return key;
  } catch {
    // Not available in this project.
  }
  return env('SUPABASE_SERVICE_ROLE_KEY');
}

async function callDatabase(env: Env, name: string, args: Record<string, unknown>) {
  const key = serverKey(env) ?? '';
  const headers: Record<string, string> = { apikey: key, 'Content-Type': 'application/json' };
  // Only the older key is a JWT.
  if (!key.startsWith('sb_')) headers.Authorization = `Bearer ${key}`;
  const response = await post(
    `${env('SUPABASE_URL')}/rest/v1/rpc/${name}`,
    headers,
    JSON.stringify(args),
  );
  if (!response.ok) throw new Error(`database_${response.status}`);
  return response;
}

function readServiceAccount(text: string | undefined): ServiceAccount | null {
  try {
    const account = JSON.parse(text ?? '');
    return account.project_id && account.client_email && account.private_key ? account : null;
  } catch {
    return null;
  }
}

const base64Url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '');

/** Exchanges a signed statement for an access token that can only send messages. */
async function googleToken(account: ServiceAccount): Promise<string> {
  if (google && google.expiresAt > Date.now() + 60_000) return google.token;
  const now = Math.floor(Date.now() / 1000);
  const encode = (part: object) => base64Url(new TextEncoder().encode(JSON.stringify(part)));
  const unsigned = `${encode({ alg: 'RS256', typ: 'JWT' })}.${encode({
    iss: account.client_email,
    scope: SCOPE,
    aud: TOKEN_URL,
    iat: now,
    exp: now + 3600,
  })}`;
  const der = atob(account.private_key.replace(/-----[^-]+-----|\s/g, ''));
  const key = await crypto.subtle.importKey(
    'pkcs8',
    Uint8Array.from(der, (char) => char.charCodeAt(0)),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(unsigned)),
  );
  const response = await post(
    TOKEN_URL,
    { 'Content-Type': 'application/x-www-form-urlencoded' },
    new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: `${unsigned}.${base64Url(signature)}`,
    }).toString(),
  );
  if (!response.ok) throw new Error(`google_${response.status}`);
  const { access_token: token, expires_in: seconds } = await response.json();
  google = { token, expiresAt: Date.now() + seconds * 1000 };
  return token;
}

/** Only what the phone needs to show or remove a notification. */
function message(offerId: string, target: Target) {
  const open = target.seconds_left > 0;
  return {
    message: {
      fid: target.installation_id,
      data: {
        event: open ? 'offer_open' : 'offer_closed',
        offer_id: offerId,
        seconds_left: String(target.seconds_left),
      },
      android: {
        // A high-priority message that shows nothing would make Firebase lower
        // the priority of the next offers.
        priority: open ? 'HIGH' : 'NORMAL',
        // Never delivered after the offer is over.
        ttl: `${open ? target.seconds_left : 60}s`,
      },
    },
  };
}

interface FcmError {
  error?: {
    details?: { errorCode?: string; fieldViolations?: { field?: string }[] }[];
  };
}

/** True when FCM says that this phone will never receive anything again. */
function isRejected(status: number, body: FcmError): boolean {
  const details = body.error?.details ?? [];
  const code = details.find((detail) => detail.errorCode)?.errorCode;
  if (code === 'UNREGISTERED' || code === 'SENDER_ID_MISMATCH') return true;
  // 400 is also the answer to a mistake of ours, which must not delete phones.
  return (
    status === 400 &&
    details.some((detail) => detail.fieldViolations?.some((v) => v.field === 'message.fid'))
  );
}

async function send(account: ServiceAccount, offerId: string, target: Target): Promise<Outcome> {
  const startedAt = Date.now();
  let code = 'network';
  for (let attempt = 0; attempt < 2; attempt++) {
    if (attempt > 0) await new Promise((resolve) => setTimeout(resolve, RETRY_MS));
    // The phone counts from when it receives this.
    const elapsed = Math.round((Date.now() - startedAt) / 1000);
    const left = target.seconds_left && target.seconds_left - elapsed;
    if (left < 0 || (left === 0 && target.seconds_left > 0)) return 'failed';
    try {
      const response = await post(
        `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(account.project_id)}/messages:send`,
        {
          Authorization: `Bearer ${await googleToken(account)}`,
          'Content-Type': 'application/json',
        },
        JSON.stringify(message(offerId, { ...target, seconds_left: left })),
      );
      if (response.ok) return 'sent';
      code = String(response.status);
      if (isRejected(response.status, await response.json().catch(() => ({})))) return 'rejected';
      // 401: the saved token stopped working.
      if (response.status === 401) google = null;
      else if (response.status !== 429 && response.status < 500) break;
    } catch (error) {
      // Only our own codes: any other text could quote a secret.
      const text = error instanceof Error ? error.message : '';
      code = /^google_\d+$/.test(text) ? text : 'network';
    }
  }
  console.error(`offer-push: FCM did not accept a message (${code})`);
  return 'failed';
}

export async function handle(request: Request, env: Env): Promise<Response> {
  if (request.method !== 'POST') return answer(405, { error: 'method_not_allowed' });

  const secret = env('PUSH_SHARED_SECRET') ?? '';
  if (secret.length < MIN_SECRET_LENGTH) {
    console.error('offer-push: PUSH_SHARED_SECRET is missing or too short');
    return answer(500, { error: 'not_configured' });
  }
  if (!(await sameSecret(request.headers.get('x-push-secret') ?? '', secret))) {
    return answer(401, { error: 'unauthorized' });
  }

  const account = readServiceAccount(env('FCM_SERVICE_ACCOUNT'));
  if (!account || !env('SUPABASE_URL') || !serverKey(env)) {
    console.error('offer-push: FCM_SERVICE_ACCOUNT or the Supabase variables are not valid');
    return answer(500, { error: 'not_configured' });
  }

  const body = await request.json().catch(() => null);
  const offerId = body?.offer_id;
  if (typeof offerId !== 'string' || !UUID.test(offerId)) {
    return answer(400, { error: 'invalid_offer_id' });
  }

  try {
    // The state now, not when the call was queued.
    const response = await callDatabase(env, 'offer_push_targets', { p_offer_id: offerId });
    const targets: Target[] = await response.json();
    const counts = { sent: 0, rejected: 0, failed: 0 };
    await Promise.all(
      targets.map(async (target) => {
        const outcome = await send(account, offerId, target);
        counts[outcome] += 1;
        if (outcome === 'rejected') {
          await callDatabase(env, 'forget_push_device', {
            p_installation_id: target.installation_id,
          });
        }
      }),
    );
    return answer(200, counts);
  } catch (error) {
    const text = error instanceof Error ? error.message : '';
    console.error(`offer-push: ${/^database_\d+$/.test(text) ? text : 'database_unreachable'}`);
    return answer(502, { error: 'database' });
  }
}

interface DenoRuntime {
  env: { get: Env };
  serve: (handler: (request: Request) => Promise<Response>) => void;
}

// Absent in the tests, which call `handle`.
const deno = (globalThis as unknown as { Deno?: DenoRuntime }).Deno;
deno?.serve((request) => handle(request, (name) => deno.env.get(name)));
