import { describe, expect, it } from 'vitest';
import { cameraErrorMessage, canSubmitCode } from './qrRules';

describe('canSubmitCode', () => {
  it('holds back only blank text', () => {
    expect(canSubmitCode('')).toBe(false);
    expect(canSubmitCode('   ')).toBe(false);
    expect(canSubmitCode('anything')).toBe(true);
    expect(canSubmitCode('  BG-001 ')).toBe(true);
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
