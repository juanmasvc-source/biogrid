export const UPDATE_CHECK_MS = 30 * 60_000;

/**
 * Looks for a newly deployed version every `UPDATE_CHECK_MS` and when the app
 * is shown again. Browsers only check on navigation, and an installed app can
 * stay open for days. Returns a stop function.
 */
export function watchForUpdates(
  registration: Pick<ServiceWorkerRegistration, 'update'>,
  page: Pick<Document, 'hidden' | 'addEventListener' | 'removeEventListener'> = document,
  intervalMs = UPDATE_CHECK_MS,
): () => void {
  // Offline or a server error: the next check tries again.
  const check = () => void registration.update().catch(() => {});
  const onVisibility = () => {
    if (!page.hidden) check();
  };
  const timer = setInterval(check, intervalMs);
  page.addEventListener('visibilitychange', onVisibility);
  return () => {
    clearInterval(timer);
    page.removeEventListener('visibilitychange', onVisibility);
  };
}
