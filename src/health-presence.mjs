const FRESHNESS_WINDOW_SECONDS = 420;

export function healthPresenceSnapshot(presence, nowMs = Date.now()) {
  const lastSeenMs = typeof presence?.last_seen_at === "string"
    ? Date.parse(presence.last_seen_at)
    : Number.NaN;
  const validTimestamp = Number.isFinite(lastSeenMs) && lastSeenMs <= nowMs;
  const ageSeconds = validTimestamp
    ? Math.floor((nowMs - lastSeenMs) / 1000)
    : null;
  const status = !validTimestamp
    ? "unknown"
    : presence?.online === true && ageSeconds < FRESHNESS_WINDOW_SECONDS
      ? "online"
      : "offline";

  return Object.freeze({
    status,
    last_heartbeat_at: validTimestamp ? new Date(lastSeenMs).toISOString() : null,
    heartbeat_age_seconds: ageSeconds,
    freshness_window_seconds: FRESHNESS_WINDOW_SECONDS,
  });
}

export function unknownHealthPresence() {
  return Object.freeze({
    status: "unknown",
    last_heartbeat_at: null,
    heartbeat_age_seconds: null,
    freshness_window_seconds: FRESHNESS_WINDOW_SECONDS,
  });
}
