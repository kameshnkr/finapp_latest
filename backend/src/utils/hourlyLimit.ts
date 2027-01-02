const HOUR_MS = 60 * 60 * 1000;

/**
 * Allows `max` calls per key in any hour. Kept in memory: it restarts with the
 * server, and each server instance counts on its own.
 */
export function hourlyLimit(max: number): (key: string) => boolean {
  const calls = new Map<string, number[]>();
  return (key) => {
    const since = Date.now() - HOUR_MS;
    for (const [k, times] of calls) {
      if (times[times.length - 1]! <= since) calls.delete(k);
    }
    const recent = (calls.get(key) ?? []).filter((t) => t > since);
    if (recent.length >= max) return false;
    calls.set(key, [...recent, Date.now()]);
    return true;
  };
}
