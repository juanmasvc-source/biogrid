const HOUR_MINUTE = new Intl.DateTimeFormat('es-EC', {
  hour: '2-digit',
  minute: '2-digit',
  hourCycle: 'h23',
});

/** Local time of a server timestamp as "HH:MM" (24 h). */
export function formatClockTime(iso: string): string {
  return HOUR_MINUTE.format(new Date(iso));
}
