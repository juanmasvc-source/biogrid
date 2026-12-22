/**
 * Runs `task` only when no earlier run is still pending; extra calls (a double
 * scan or a double click) resolve to null without calling it.
 */
export function singleFlight<A extends unknown[], R>(
  task: (...args: A) => Promise<R>,
): (...args: A) => Promise<R | null> {
  let running = false;
  return async (...args) => {
    if (running) return null;
    running = true;
    try {
      return await task(...args);
    } finally {
      running = false;
    }
  };
}
