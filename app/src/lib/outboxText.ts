import { formatClockTime } from './clockTime';
import type { OutboxEntry, SendFailure } from './outbox';

const LEVEL = { empty: 'Vacío', p50: '50 %', p75: '75 %', p80_90: '80-90 %' } as const;

/** What the user did, for example "Contenedor A: 80-90 %, limpio confirmado (14:05)". */
export function entryText(entry: OutboxEntry): string {
  const time = formatClockTime(new Date(entry.savedAt).toISOString());
  const what =
    entry.kind === 'qr'
      ? 'código QR de la recogida'
      : `${LEVEL[entry.fillLevel]}, ${entry.clean ? 'limpio confirmado' : 'sin confirmar limpio'}`;
  return `${entry.binLabel}: ${what} (${time})`;
}

const FAILURE: Record<SendFailure, string> = {
  request_active:
    'No se aplicó: cuando llegó, el contenedor ya tenía una solicitud en curso.',
  collected: 'No se aplicó: el contenedor ya fue recogido. Revisa cómo está ahora.',
  rejected:
    'No se aplicó: la recicladora rechazó el contenedor por contaminación. Revísalo y vuelve a confirmar.',
  changed: 'No se aplicó: hay un cambio más nuevo de este contenedor. Revisa cómo está ahora.',
  wrong_code:
    'No se registró: este código QR no corresponde a tu recolección. Revisa el contenedor y vuelve a escanear.',
  overdue:
    'No se registró: el código llegó después del plazo para recoger. Si ya tienes el contenedor, avisa al equipo.',
  not_active:
    'No se registró: cuando llegó el código, esta recolección ya no era tuya. Puede que se acabara el plazo. Si ya tienes el contenedor, avisa al equipo.',
  refused: 'El servidor no lo aceptó. Revisa el estado y vuelve a hacerlo.',
};

export function failureText(failure: SendFailure): string {
  // A list written by another version can hold a reason unknown to this one.
  return FAILURE[failure] ?? FAILURE.refused;
}
