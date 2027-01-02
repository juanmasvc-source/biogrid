import { act, createElement } from 'react';
import type { Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { AuthContextValue } from './authContext';

type Session = { user: { id: string } } | null;

/** The provider with a fake Supabase client. `steps` records what reaches it. */
const fake = vi.hoisted(() => {
  const steps: string[] = [];
  const state = { announce: (() => {}) as (event: string, session: unknown) => void };
  const profile = { id: 'user-1', org_id: null, role: 'recycler', on_shift: false };
  const auth = {
    onAuthStateChange: (callback: typeof state.announce) => {
      state.announce = callback;
      return { data: { subscription: { unsubscribe() {} } } };
    },
    signInWithPassword: vi.fn(),
    signOut: vi.fn(),
  };
  const from = () => ({
    select: () => ({
      eq: () => ({
        maybeSingle: async () => {
          steps.push('read profile');
          return { data: profile, error: null };
        },
      }),
    }),
  });
  return { steps, state, auth, from, endShift: vi.fn() };
});
vi.mock('../lib/supabase', () => ({ supabase: { auth: fake.auth, from: fake.from } }));
vi.mock('../recycler/recyclerApi', () => ({ endShift: fake.endShift }));
const sharing = vi.hoisted(() => ({ stopSharing: vi.fn() }));
vi.mock('../recycler/sharing', () => sharing);
const push = vi.hoisted(() => ({ forgetPhone: vi.fn() }));
vi.mock('../push/push', () => push);

let context: AuthContextValue;
let root: Root;
let stored: Map<string, string>;

const announce = (session: Session) =>
  act(async () => fake.state.announce(session ? 'SIGNED_IN' : 'SIGNED_OUT', session));
const session: Session = { user: { id: 'user-1' } };

beforeEach(async () => {
  vi.resetModules();
  vi.clearAllMocks();
  sharing.stopSharing.mockReset();
  fake.steps.length = 0;
  stored = new Map([['biogrid.shiftOn', 'user-1']]);
  // There is no DOM library here: just enough for React to run effects.
  class HTMLIFrameElement {}
  const page = { nodeType: 9, addEventListener() {}, activeElement: null };
  vi.stubGlobal('window', Object.assign(globalThis, { HTMLIFrameElement, document: page }));
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => stored.get(key) ?? null,
    setItem: (key: string, value: string) => void stored.set(key, value),
    removeItem: (key: string) => void stored.delete(key),
  });
  fake.endShift.mockImplementation(async () => {
    fake.steps.push('end shift');
    return true;
  });
  // Like supabase-js, the session is announced before the call returns.
  fake.auth.signInWithPassword.mockImplementation(async () => {
    fake.state.announce('SIGNED_IN', session);
    return { error: null };
  });
  fake.auth.signOut.mockImplementation(async () => {
    fake.steps.push('sign out');
    fake.state.announce('SIGNED_OUT', null);
    return { error: null };
  });
  const { createRoot } = await import('react-dom/client');
  const { AuthProvider } = await import('./AuthProvider');
  const { useAuth } = await import('./authContext');
  function Probe() {
    context = useAuth();
    return null;
  }
  const container = { nodeType: 1, tagName: 'DIV', ownerDocument: page, addEventListener() {} };
  root = createRoot(container as unknown as Element);
  await act(async () =>
    root.render(createElement(AuthProvider, null, createElement(Probe))),
  );
});
afterEach(async () => {
  await act(async () => root.unmount());
  vi.unstubAllGlobals();
});

const signIn = () => act(async () => void (await context.signIn('a@example.invalid', 'x')));

describe('password sign-in', () => {
  it('turns the shift off before the profile is read', async () => {
    await announce(null);
    await signIn();
    expect(fake.steps).toEqual(['end shift', 'read profile']);
    expect(context.state.status).toBe('ready');
    expect(stored.size).toBe(0);
  });

  it('does not go on until the shift is off', async () => {
    fake.endShift.mockResolvedValueOnce(false);
    await announce(null);
    await signIn();
    expect(context.state.status).toBe('profile_error');
    expect(fake.steps).toEqual([]);

    await act(async () => context.reloadProfile());
    expect(fake.steps).toEqual(['end shift', 'read profile']);
    expect(context.state.status).toBe('ready');
  });

  it('keeps the screen during a try in the background', async () => {
    fake.endShift.mockResolvedValueOnce(false);
    await announce(null);
    await signIn();
    let answer!: (done: boolean) => void;
    fake.endShift.mockReturnValueOnce(new Promise((resolve) => (answer = resolve)));
    await act(async () => context.reloadProfile(true));
    expect(context.state.status).toBe('profile_error');
    expect(context.userId).toBe('user-1');
    await act(async () => answer(true));
    expect(context.state.status).toBe('ready');
  });

  it('leaves nothing pending after a wrong password', async () => {
    fake.auth.signInWithPassword.mockResolvedValueOnce({
      error: { code: 'invalid_credentials', status: 400 },
    });
    await announce(null);
    await signIn();
    await announce(session);
    expect(fake.steps).toEqual(['read profile']);
  });
});

describe('a saved session', () => {
  it('does not touch the shift: the recycler screen asks the server', async () => {
    await announce(session);
    expect(fake.steps).toEqual(['read profile']);
    expect(stored.size).toBe(1);
  });

  it('writes nothing when the session expires', async () => {
    await announce(session);
    await announce(null);
    expect(context.state.status).toBe('signed_out');
    expect(fake.endShift).not.toHaveBeenCalled();
  });
});

describe('sign out', () => {
  it('stops the location sharing before asking the server', async () => {
    await announce(session);
    sharing.stopSharing.mockImplementation(() => fake.steps.push('stop sharing'));
    await act(async () => void (await context.signOut()));
    expect(fake.steps.slice(1, 4)).toEqual(['stop sharing', 'end shift', 'sign out']);
  });

  it('stops it too when the session ends by itself', async () => {
    await announce(session);
    expect(sharing.stopSharing).not.toHaveBeenCalled();
    await announce(null);
    expect(sharing.stopSharing).toHaveBeenCalled();
  });

  it('forgets the phone whenever there is no session, and never before', async () => {
    await announce(session);
    expect(push.forgetPhone).not.toHaveBeenCalled();
    await act(async () => void (await context.signOut()));
    expect(push.forgetPhone).toHaveBeenCalledTimes(1);
    // Also when it ends by itself.
    await announce(session);
    await announce(null);
    expect(push.forgetPhone).toHaveBeenCalledTimes(2);
  });

  it('turns the shift off, then signs out', async () => {
    await announce(session);
    fake.steps.length = 0;
    await act(async () => void (await context.signOut()));
    expect(fake.steps).toEqual(['end shift', 'sign out']);
    expect(stored.size).toBe(0);
  });

  it('signs out without internet; the server ends the shift later', async () => {
    fake.endShift.mockResolvedValue(false);
    await announce(session);
    await act(async () => void (await context.signOut()));
    expect(context.state.status).toBe('signed_out');
  });
});
