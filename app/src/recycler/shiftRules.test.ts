import { describe, expect, it } from 'vitest';
import { parseLatLon } from './position';
import { canRetryLocation, shiftNotice } from './shiftRules';

describe('shiftNotice', () => {
  it('says nothing off shift, whatever the location status', () => {
    expect(shiftNotice(false, 'shared')).toBeNull();
    expect(shiftNotice(false, 'denied')).toBeNull();
  });

  it('confirms an active location', () => {
    expect(shiftNotice(true, 'shared')?.tone).toBe('ok');
    expect(canRetryLocation('shared')).toBe(false);
  });

  it('does not offer a retry while locating', () => {
    expect(shiftNotice(true, 'locating')?.tone).toBe('neutral');
    expect(canRetryLocation('locating')).toBe(false);
  });

  it.each(['denied', 'unavailable', 'send_failed'] as const)(
    'warns that no offers will arrive when the location is %s',
    (status) => {
      const notice = shiftNotice(true, status);
      expect(notice?.tone).toBe('err');
      expect(notice?.text).toContain('no recibirás ofertas');
      expect(canRetryLocation(status)).toBe(true);
    },
  );
});

describe('shiftNotice in the Android app', () => {
  it('promises notices while minimized only when the phone is registered', () => {
    expect(shiftNotice(true, 'shared', true, 'ready')).toMatchObject({ tone: 'ok' });
    expect(shiftNotice(true, 'shared', true, 'ready')?.text).toContain('minimizada');
    for (const push of ['blocked', 'failed', null] as const) {
      expect(shiftNotice(true, 'shared', true, push)?.text).not.toContain('minimizada');
    }
  });

  it('says what to do when the notices are blocked or not available', () => {
    expect(shiftNotice(true, 'shared', true, 'blocked')).toMatchObject({ tone: 'warn' });
    expect(shiftNotice(true, 'shared', true, 'blocked')?.text).toContain('Notificaciones > Ofertas');
    expect(shiftNotice(true, 'shared', true, 'failed')?.text).toContain('Mantén BioGrid abierto');
  });

  it('never mentions notices on the web', () => {
    expect(shiftNotice(true, 'shared', false, null)?.text).toContain('Mantén esta pantalla abierta');
  });

  it('sends to the phone settings, not the browser, when location is denied', () => {
    expect(shiftNotice(true, 'denied', true)?.text).toContain('Ajustes > Aplicaciones');
  });

  it('warns that without notifications it only shares on screen', () => {
    const notice = shiftNotice(true, 'foreground_only', true);
    expect(notice).toMatchObject({ tone: 'warn' });
    expect(notice?.text).toContain('solo con BioGrid abierto');
    expect(canRetryLocation('foreground_only')).toBe(true);
  });
});

describe('parseLatLon', () => {
  it('reads latitude first', () => {
    expect(parseLatLon('0.0020, 0.0030')).toEqual({ latitude: 0.002, longitude: 0.003 });
  });

  it.each([undefined, '', '1', '1,', 'a,b', '1,2,3', '91,0', '0,181'])('rejects %s', (raw) => {
    expect(parseLatLon(raw)).toBeNull();
  });
});
