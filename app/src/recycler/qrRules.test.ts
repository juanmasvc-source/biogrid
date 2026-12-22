import { describe, expect, it, vi } from 'vitest';
import { OFFLINE } from '../lib/requestErrors';
import {
  cameraErrorMessage,
  canSubmitCode,
  collectFailure,
  collectNotice,
  COLLECTED_NOTICE,
  singleFlight,
} from './qrRules';

describe('canSubmitCode', () => {
  it('holds back only blank text', () => {
    expect(canSubmitCode('')).toBe(false);
    expect(canSubmitCode('   ')).toBe(false);
    expect(canSubmitCode('anything')).toBe(true);
    expect(canSubmitCode('  BG-001 ')).toBe(true);
  });
});

describe('collectFailure', () => {
  it('reads connection and session problems from the status first', () => {
    expect(collectFailure(undefined, 0)).toBe('offline');
    expect(collectFailure('', 0)).toBe('offline');
    expect(collectFailure('PGRST301', 401)).toBe('session');
  });

  it('reads server answers from the SQLSTATE code', () => {
    expect(collectFailure('P0002', 404)).toBe('no_match');
    expect(collectFailure('42501', 403)).toBe('forbidden');
    expect(collectFailure('22023', 400)).toBe('empty');
    expect(collectFailure('XX000', 500)).toBe('failed');
    expect(collectFailure(undefined, 500)).toBe('failed');
  });
});

describe('collectNotice', () => {
  it('tells a wrong code from a pickup that is no longer active', () => {
    expect(collectNotice('no_match', true).text).toMatch(/no corresponde a tu recolección/);
    expect(collectNotice('no_match', true).tone).toBe('err');
    expect(collectNotice('no_match', false).text).toMatch(/ya no está vigente/);
    expect(collectNotice('no_match', false).tone).toBe('warn');
    expect(collectNotice('no_match', null).text).toMatch(/recolección vigente/);
  });

  it('gives a clear message for every other failure', () => {
    expect(collectNotice('offline', null).text).toBe(OFFLINE);
    expect(collectNotice('session', null).text).toMatch(/sesión venció/);
    expect(collectNotice('forbidden', null).text).toMatch(/no puede registrar/);
    expect(collectNotice('empty', null).text).toMatch(/Escribe o escanea/);
    expect(collectNotice('failed', null).text).toMatch(/No pudimos registrar/);
  });

  it('confirms a registered pickup', () => {
    expect(COLLECTED_NOTICE).toEqual({ text: 'Recolección registrada.', tone: 'ok' });
  });
});

describe('cameraErrorMessage', () => {
  const named = (name: string) => Object.assign(new Error('x'), { name });

  it('explains a denied permission', () => {
    expect(cameraErrorMessage(named('NotAllowedError'))).toMatch(/No diste permiso/);
  });

  it('explains a missing camera, also as reported by qr-scanner', () => {
    expect(cameraErrorMessage(named('NotFoundError'))).toMatch(/No encontramos una cámara/);
    expect(cameraErrorMessage('Camera not found.')).toMatch(/No encontramos una cámara/);
  });

  it('falls back to a general message that offers the manual field', () => {
    expect(cameraErrorMessage(named('NotReadableError'))).toMatch(/Otra aplicación/);
    expect(cameraErrorMessage(undefined)).toMatch(/a mano/);
  });
});

describe('singleFlight', () => {
  it('ignores calls while the first one is pending (double scan or click)', async () => {
    let finish: (value: string) => void = () => {};
    const task = vi.fn<(code: string) => Promise<string>>(
      () => new Promise((resolve) => (finish = resolve)),
    );
    const once = singleFlight(task);

    const first = once('A');
    await expect(once('A')).resolves.toBeNull();
    await expect(once('B')).resolves.toBeNull();
    finish('done');
    await expect(first).resolves.toBe('done');
    expect(task).toHaveBeenCalledTimes(1);
  });

  it('allows a new call once the previous one ended, even after a failure', async () => {
    const task = vi.fn().mockRejectedValueOnce(new Error('boom')).mockResolvedValueOnce('ok');
    const once = singleFlight(task);
    await expect(once()).rejects.toThrow('boom');
    await expect(once()).resolves.toBe('ok');
    expect(task).toHaveBeenCalledTimes(2);
  });
});
