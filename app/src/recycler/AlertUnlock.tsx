import { useSyncExternalStore } from 'react';
import { enableOfferAlert, isAlertBlocked, subscribeAlertBlocked } from './offerAlert';

/** Shown on shift while the browser still needs a tap to allow the offer alert. */
export function AlertUnlock({ onShift }: { onShift: boolean }) {
  const blocked = useSyncExternalStore(subscribeAlertBlocked, isAlertBlocked);
  if (!onShift || !blocked) return null;
  return (
    <button type="button" className="btn btn-block btn-unlock" onClick={enableOfferAlert}>
      Activar sonido y vibración
    </button>
  );
}
