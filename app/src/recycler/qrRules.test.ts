import { describe, expect, it } from 'vitest';
import { OFFLINE } from '../lib/requestErrors';
import {
  cameraErrorMessage,
  canSubmitCode,
  collectFailure,
  collectNotice,
  COLLECTED_NOTICE,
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
    expect(collectFailure('55000', 500)).toBe('overdue');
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

  it('explains a code rejected because the deadline passed', () => {
    expect(collectNotice('overdue', false).text).toMatch(/Se acabó el plazo/);
    expect(collectNotice('overdue', true).tone).toBe('err');
  });

  it.each(['offline', 'failed'] as const)(
    'does not claim a failure (%s) when the pickup is gone: the reply may be lost',
    (failure) => {
      expect(collectNotice(failure, false).text).toMatch(/puede que ya esté registrada/);
      expect(collectNotice(failure, true).tone).toBe('err');
    },
  );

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
