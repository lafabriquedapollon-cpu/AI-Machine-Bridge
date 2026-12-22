import assert from "node:assert/strict";
import { healthPresenceSnapshot, unknownHealthPresence } from "../src/health-presence.mjs";

const now = Date.parse("2026-12-22T12:00:00.000Z");
const snapshot = (ageMs, online = true) => healthPresenceSnapshot({
  online,
  last_seen_at: new Date(now - ageMs).toISOString(),
}, now);

assert.deepEqual(unknownHealthPresence(), {
  status: "unknown",
  last_heartbeat_at: null,
  heartbeat_age_seconds: null,
  freshness_window_seconds: 420,
});
assert.equal(healthPresenceSnapshot(null, now).status, "unknown");
assert.equal(snapshot(0).status, "online");
assert.deepEqual(Object.keys(snapshot(0)).sort(), [
  "freshness_window_seconds",
  "heartbeat_age_seconds",
  "last_heartbeat_at",
  "status",
]);
assert.equal(snapshot(419_999).heartbeat_age_seconds, 419);
assert.equal(snapshot(419_999).status, "online");
assert.equal(snapshot(420_000).status, "offline");
assert.equal(snapshot(600_000).status, "offline");
assert.equal(snapshot(60_000, false).status, "offline");
assert.equal(healthPresenceSnapshot({ online: true, last_seen_at: "bad" }, now).status, "unknown");
assert.equal(healthPresenceSnapshot({ online: true, last_seen_at: new Date(now + 1000).toISOString() }, now).status, "unknown");
assert.equal(healthPresenceSnapshot({ online: true }, now).last_heartbeat_at, null);

console.log("12/12 PASS: bounded heartbeat freshness and unknown-state contract");
