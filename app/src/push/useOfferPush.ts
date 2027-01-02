import { useEffect, useState } from 'react';
import { watchOfferPush, type PushStatus } from './push';

/** Notifications of offers while on shift; null on the web, off shift, and at first. */
export function useOfferPush(onShift: boolean): PushStatus | null {
  const [status, setStatus] = useState<PushStatus | null>(null);
  useEffect(() => {
    if (!onShift) return;
    const stop = watchOfferPush(setStatus);
    return () => {
      stop();
      setStatus(null);
    };
  }, [onShift]);
  return status;
}
