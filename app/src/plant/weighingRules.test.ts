import { describe, expect, it } from 'vitest';
import { OFFLINE, UNCONFIRMED } from '../lib/requestErrors';
import {
  checkWeighing,
  confirmLabel,
  formatKg,
  netOf,
  parseKg,
  startOfLocalDay,
  WEIGH_NOTICE,
  WEIGHED_NOTICE,
  weighFailure,
} from './weighingRules';

describe('parseKg', () => {
  it('accepts a comma or a dot as decimal separator', () => {
    expect(parseKg('12,5')).toEqual({ kind: 'ok', value: 12.5 });
    expect(parseKg('12.5')).toEqual({ kind: 'ok', value: 12.5 });
    expect(parseKg(' 7 ')).toEqual({ kind: 'ok', value: 7 });
    expect(parseKg('0,05')).toEqual({ kind: 'ok', value: 0.05 });
    expect(parseKg('-1,5')).toEqual({ kind: 'ok', value: -1.5 });
  });

  it('rejects blank, non-numeric, thousands-style and over-precise text', () => {
    expect(parseKg('  ')).toEqual({ kind: 'blank' });
    expect(parseKg('abc')).toEqual({ kind: 'invalid' });
    expect(parseKg('1.234,5')).toEqual({ kind: 'invalid' });
    expect(parseKg('12,')).toEqual({ kind: 'invalid' });
    expect(parseKg(',5')).toEqual({ kind: 'invalid' });
    expect(parseKg('1e3')).toEqual({ kind: 'invalid' });
    expect(parseKg('1,234')).toEqual({ kind: 'too_precise' });
  });
});

describe('checkWeighing', () => {
  it('computes the net weight without floating-point drift', () => {
    expect(checkWeighing('12,3', '0,1')).toEqual({
      ok: true,
      grossKg: 12.3,
      tareKg: 0.1,
      netKg: 12.2,
    });
  });

  it('treats a blank tare as no tare', () => {
    expect(checkWeighing('20', '')).toEqual({ ok: true, grossKg: 20, tareKg: null, netKg: 20 });
  });

  it('allows tare equal to gross and tare zero', () => {
    expect(checkWeighing('5', '5')).toMatchObject({ ok: true, netKg: 0 });
    expect(checkWeighing('5', '0')).toMatchObject({ ok: true, netKg: 5, tareKg: 0 });
  });

  it('requires gross > 0', () => {
    expect(checkWeighing('', '1')).toEqual({ ok: false, error: 'Escribe el peso bruto.' });
    expect(checkWeighing('0', '')).toMatchObject({ ok: false, error: /mayor que 0/ });
    expect(checkWeighing('-3', '')).toMatchObject({ ok: false, error: /mayor que 0/ });
    expect(checkWeighing('x', '')).toMatchObject({ ok: false, error: /como número/ });
    expect(checkWeighing('1,234', '')).toMatchObject({ ok: false, error: /2 decimales/ });
  });

  it('requires 0 <= tare <= gross', () => {
    expect(checkWeighing('10', '-1')).toMatchObject({ ok: false, error: /negativa/ });
    expect(checkWeighing('10', '10,01')).toMatchObject({ ok: false, error: /mayor que el peso/ });
    expect(checkWeighing('10', 'x')).toMatchObject({ ok: false, error: /tara como número/ });
    expect(checkWeighing('10', '0,001')).toMatchObject({ ok: false, error: /decimales en la tara/ });
  });
});

describe('formatting', () => {
  it('shows kilograms with a decimal comma', () => {
    expect(formatKg(12.5)).toBe('12,5 kg');
    expect(formatKg(3)).toBe('3 kg');
    expect(confirmLabel(12.2)).toBe('Confirmar peso: 12,2 kg neto');
  });

  it('computes the net weight of a stored batch', () => {
    expect(netOf(12.3, 0.1)).toBe(12.2);
    expect(netOf(8, null)).toBe(8);
  });

  it('starts the day at local midnight', () => {
    const start = new Date(startOfLocalDay(new Date(2026, 11, 22, 15, 30)));
    expect([start.getFullYear(), start.getMonth(), start.getDate()]).toEqual([2026, 11, 22]);
    expect([start.getHours(), start.getMinutes(), start.getSeconds()]).toEqual([0, 0, 0]);
  });
});

describe('weighFailure', () => {
  it('reads connection and session problems from the status first', () => {
    expect(weighFailure('', 0)).toBe('unconfirmed');
    expect(weighFailure('PGRST301', 401)).toBe('session');
  });

  it('reads server answers from the SQLSTATE code', () => {
    expect(weighFailure('55000', 400)).toBe('already_weighed');
    expect(weighFailure('22023', 400)).toBe('invalid');
    expect(weighFailure('22003', 400)).toBe('invalid');
    expect(weighFailure('P0002', 404)).toBe('not_found');
    expect(weighFailure('42501', 403)).toBe('forbidden');
    expect(weighFailure('XX000', 500)).toBe('failed');
  });

  it('has a clear Spanish message for each case', () => {
    expect(WEIGH_NOTICE.already_weighed.text).toMatch(/ya fue pesado/);
    expect(WEIGH_NOTICE.invalid.text).toMatch(/Revisa el peso/);
    expect(WEIGH_NOTICE.offline.text).toBe(OFFLINE);
    expect(WEIGH_NOTICE.unconfirmed.text).toBe(UNCONFIRMED);
    expect(WEIGH_NOTICE.session.text).toMatch(/sesión venció/);
    expect(WEIGH_NOTICE.forbidden.text).toMatch(/no puede registrar pesajes/);
    expect(WEIGHED_NOTICE).toEqual({ text: 'Pesaje registrado.', tone: 'ok' });
  });
});
