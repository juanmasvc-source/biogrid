/** Never log or display a position: it is only sent to recycler_locations. */
export interface Position {
  latitude: number;
  longitude: number;
}

export type PositionResult = Position | 'denied' | 'unavailable';

/** Parses "lat,lon"; null when it is missing or not a valid coordinate. */
export function parseLatLon(raw: string | undefined): Position | null {
  const parts = (raw ?? '').split(',').map((part) => part.trim());
  if (parts.length !== 2 || parts.includes('')) return null;
  const [latitude, longitude] = parts.map(Number);
  const valid = Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180;
  return valid ? { latitude, longitude } : null;
}

// Development only. A production build replaces DEV with `false` and drops the
// other branch, so the variable has no effect and its value is not bundled.
const devPosition = import.meta.env.DEV
  ? parseLatLon(import.meta.env.VITE_DEV_FAKE_LOCATION)
  : null;

export function getPosition(): Promise<PositionResult> {
  if (devPosition) return Promise.resolve(devPosition);
  if (!('geolocation' in navigator)) return Promise.resolve('unavailable');
  return new Promise((resolve) => {
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => resolve({ latitude: coords.latitude, longitude: coords.longitude }),
      (error) => resolve(error.code === error.PERMISSION_DENIED ? 'denied' : 'unavailable'),
      { enableHighAccuracy: true, timeout: 20_000, maximumAge: 30_000 },
    );
  });
}
