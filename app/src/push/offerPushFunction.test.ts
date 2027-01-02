import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';

/** The Edge Function supabase/functions/offer-push against fake servers. All values are FAKE. */
const SECRET = 'fake-shared-secret-'.padEnd(64, 'x');
const OFFER = '00000000-0000-4000-8000-00000000000a';
const env: Record<string, string | undefined> = {};

interface Call {
  url: string;
  headers: Record<string, string>;
  body: string;
}
let calls: Call[];
/** Answers of FCM, in order; the last one repeats. */
let fcm: (() => Response)[];
let targets: unknown;
let publicKey: CryptoKey;
let account: string;
let handle: typeof import('../../../supabase/functions/offer-push/index').handle;

const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status });
const fcmError = (status: number, detail: object) => () =>
  json(status, { error: { message: 'do not repeat this', details: [detail] } });
const to = (part: string) => calls.filter((call) => call.url.includes(part));
const sent = () => to('messages:send').map((call) => JSON.parse(call.body).message);

beforeAll(async () => {
  const pair = await crypto.subtle.generateKey(
    {
      name: 'RSASSA-PKCS1-v1_5',
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: 'SHA-256',
    },
    true,
    ['sign', 'verify'],
  );
  publicKey = pair.publicKey;
  const der = new Uint8Array(await crypto.subtle.exportKey('pkcs8', pair.privateKey));
  // Put together here so that no file looks like it holds a key.
  const label = ['PRIVATE', 'KEY'].join(' ');
  account = JSON.stringify({
    project_id: 'fake-project',
    client_email: 'sender@example.invalid',
    private_key: `-----BEGIN ${label}-----\n${btoa(String.fromCharCode(...der))}\n-----END ${label}-----\n`,
  });
});

beforeEach(async () => {
  vi.resetModules();
  // A wait ends at once, and the clock moves on by as much.
  vi.useFakeTimers({ toFake: ['setTimeout', 'Date'] });
  vi.setTimerTickMode('nextTimerAsync');
  calls = [];
  fcm = [() => json(200, { name: 'x' })];
  targets = [{ installation_id: 'FAKE-phone-1', seconds_left: 57 }];
  Object.assign(env, {
    PUSH_SHARED_SECRET: SECRET,
    FCM_SERVICE_ACCOUNT: account,
    SUPABASE_URL: 'https://project.example.invalid',
    SUPABASE_SERVICE_ROLE_KEY: 'fake.service.jwt',
    SUPABASE_SECRET_KEYS: undefined,
  });
  vi.stubGlobal('fetch', async (url: string, init: RequestInit) => {
    calls.push({ url, headers: init.headers as Record<string, string>, body: String(init.body) });
    expect(init.redirect).toBe('error');
    if (url.endsWith('/offer_push_targets')) {
      return targets instanceof Response ? targets : json(200, targets);
    }
    if (url.endsWith('/forget_push_device')) return new Response(null, { status: 204 });
    if (url === 'https://oauth2.googleapis.com/token') {
      return json(200, { access_token: 'google-token', expires_in: 3599 });
    }
    return (fcm.length > 1 ? fcm.shift()! : fcm[0])();
  });
  vi.spyOn(console, 'error').mockImplementation(() => {});
  ({ handle } = await import('../../../supabase/functions/offer-push/index'));
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

async function call(body: unknown = { offer_id: OFFER }, secret: string | null = SECRET) {
  const response = await handle(
    new Request('https://function.example.invalid', {
      method: 'POST',
      headers: secret === null ? {} : { 'x-push-secret': secret },
      body: typeof body === 'string' ? body : JSON.stringify(body),
    }),
    (name) => env[name],
  );
  return { status: response.status, body: await response.json() };
}

describe('who can call it', () => {
  it.each([null, '', 'wrong', `${SECRET}x`])('refuses the secret %j and asks nothing', async (secret) => {
    expect((await call(undefined, secret)).status).toBe(401);
    expect(calls).toEqual([]);
  });

  it.each([undefined, '', 'short'])('never accepts a call while its own secret is %j', async (own) => {
    env.PUSH_SHARED_SECRET = own;
    expect((await call(undefined, own ?? '')).status).toBe(500);
    expect(calls).toEqual([]);
  });

  it.each(['not json', {}, { offer_id: 7 }, { offer_id: 'x' }])('refuses the body %j', async (body) => {
    expect((await call(body)).status).toBe(400);
    expect(calls).toEqual([]);
  });

  it('says that it is not configured with a broken service account', async () => {
    env.FCM_SERVICE_ACCOUNT = '{"project_id":"x"}';
    expect(await call()).toEqual({ status: 500, body: { error: 'not_configured' } });
  });
});

describe('an open offer', () => {
  it('goes with high priority, only for the time left, and with nothing else inside', async () => {
    expect(await call()).toEqual({ status: 200, body: { sent: 1, rejected: 0, failed: 0 } });
    expect(sent()).toEqual([
      {
        fid: 'FAKE-phone-1',
        data: { event: 'offer_open', offer_id: OFFER, seconds_left: '57' },
        android: { priority: 'HIGH', ttl: '57s' },
      },
    ]);
    expect(to('messages:send')[0].url).toContain('/projects/fake-project/');
    expect(to('messages:send')[0].headers.Authorization).toBe('Bearer google-token');
  });

  it('signs the request for the Google token, and keeps the token', async () => {
    await call();
    await call();
    expect(to('oauth2')).toHaveLength(1);
    const [header, claims, signature] = new URLSearchParams(to('oauth2')[0].body)
      .get('assertion')!
      .split('.');
    const bytes = (text: string) =>
      Uint8Array.from(atob(text.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
    expect(
      await crypto.subtle.verify(
        'RSASSA-PKCS1-v1_5',
        publicKey,
        bytes(signature),
        new TextEncoder().encode(`${header}.${claims}`),
      ),
    ).toBe(true);
    expect(JSON.parse(new TextDecoder().decode(bytes(claims)))).toMatchObject({
      iss: 'sender@example.invalid',
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
    });
  });

  it('sends nothing when the offer is unknown or nobody has a phone', async () => {
    targets = [];
    expect((await call()).body).toEqual({ sent: 0, rejected: 0, failed: 0 });
    expect(sent()).toEqual([]);
  });
});

it('tells every phone that the offer is over, with normal priority', async () => {
  targets = [
    { installation_id: 'FAKE-phone-1', seconds_left: 0 },
    { installation_id: 'FAKE-phone-2', seconds_left: 0 },
  ];
  expect((await call()).body).toMatchObject({ sent: 2 });
  expect(sent().map((m) => [m.fid, m.data.event, m.android.priority]).sort()).toEqual([
    ['FAKE-phone-1', 'offer_closed', 'NORMAL'],
    ['FAKE-phone-2', 'offer_closed', 'NORMAL'],
  ]);
});

describe('the server key', () => {
  it('uses the older key as a JWT', async () => {
    await call();
    expect(to('/rpc/')[0].headers).toMatchObject({
      apikey: 'fake.service.jwt',
      Authorization: 'Bearer fake.service.jwt',
    });
  });

  it('prefers the newer key, which is not a JWT', async () => {
    env.SUPABASE_SECRET_KEYS = '{"default":"sb_secret_fake"}';
    await call();
    expect(to('/rpc/')[0].headers.apikey).toBe('sb_secret_fake');
    expect(to('/rpc/')[0].headers).not.toHaveProperty('Authorization');
  });
});

describe('when FCM refuses', () => {
  it.each([
    [404, { errorCode: 'UNREGISTERED' }],
    [403, { errorCode: 'SENDER_ID_MISMATCH' }],
    [400, { fieldViolations: [{ field: 'message.fid' }] }],
  ])('forgets the phone on %i %j', async (status, detail) => {
    fcm = [fcmError(status, detail)];
    expect((await call()).body).toEqual({ sent: 0, rejected: 1, failed: 0 });
    expect(to('forget_push_device').map((c) => JSON.parse(c.body))).toEqual([
      { p_installation_id: 'FAKE-phone-1' },
    ]);
  });

  it.each([
    [400, { fieldViolations: [{ field: 'message.android.ttl' }] }],
    [403, { reason: 'SERVICE_DISABLED' }],
  ])('keeps the phone when the mistake is ours (%i %j), without retrying', async (status, detail) => {
    fcm = [fcmError(status, detail)];
    expect((await call()).body).toEqual({ sent: 0, rejected: 0, failed: 1 });
    expect(to('forget_push_device')).toEqual([]);
    expect(sent()).toHaveLength(1);
  });

  it('tries once more after a temporary failure, with the time that is left', async () => {
    fcm = [() => json(503, {}), () => json(200, {})];
    expect((await call()).body).toMatchObject({ sent: 1 });
    expect(sent()).toHaveLength(2);
    expect(Number(sent()[1].data.seconds_left)).toBeLessThan(57);
  });

  it('gives up after the second failure and keeps the phone', async () => {
    fcm = [() => json(503, {})];
    expect((await call()).body).toEqual({ sent: 0, rejected: 0, failed: 1 });
    expect(sent()).toHaveLength(2);
    expect(to('forget_push_device')).toEqual([]);
  });

  it('asks for a new Google token when the saved one stopped working', async () => {
    fcm = [() => json(401, {}), () => json(200, {})];
    expect((await call()).body).toMatchObject({ sent: 1 });
    expect(to('oauth2')).toHaveLength(2);
  });

  it('does not send an offer that ran out while retrying', async () => {
    targets = [{ installation_id: 'FAKE-phone-1', seconds_left: 1 }];
    fcm = [() => json(503, {})];
    expect((await call()).body).toMatchObject({ failed: 1 });
    expect(sent()).toHaveLength(1);
  });
});

it('reports a database failure, and never logs a secret, a phone, or an error text', async () => {
  targets = json(500, { message: 'do not repeat this' });
  expect(await call()).toEqual({ status: 502, body: { error: 'database' } });
  targets = [{ installation_id: 'FAKE-phone-1', seconds_left: 57 }];
  fcm = [fcmError(503, {})];
  await call();
  const logged = vi.mocked(console.error).mock.calls.flat().join('\n');
  expect(logged).toContain('database_500');
  expect(logged).toContain('503');
  for (const text of [SECRET, 'FAKE-phone-1', 'google-token', 'do not repeat this', 'fake.service.jwt']) {
    expect(logged).not.toContain(text);
  }
});
