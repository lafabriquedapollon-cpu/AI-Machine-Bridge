import assert from "node:assert/strict";
import { commitWorkspaceDraft } from "../src/workspace-commit-atomic.mjs";

const request = {
  id: "22222222-2222-4222-8222-222222222222",
  device: "device-1",
  actor: "owner-1",
  hash: "a".repeat(64),
  filename: "note.txt",
  now: 1000,
};

function makeDb({ auditFails = false, status = "draft", existingAudit = false, expiresAt = 1500 } = {}) {
  const state = {
    status,
    expiresAt,
    audit: existingAudit ? [{ id: request.id, actor: request.actor, action: "submitted", hash: request.hash }] : [],
    batches: 0,
  };
  const db = {
    prepare(sql) {
      const statement = { sql, values: [], bind(...values) { this.values = values; return this; } };
      return statement;
    },
    async batch(statements) {
      state.batches += 1;
      const before = structuredClone(state);
      try {
        assert.equal(statements.length, 2);
        const [transition, audit] = statements;
        const transitionOk = state.status === "draft" &&
          state.expiresAt > transition.values[3] &&
          transition.values[0] === request.id && transition.values[1] === request.device &&
          transition.values[2] === request.actor && transition.values[4] === request.hash;
        if (transitionOk) state.status = "pending";
        const auditOk = transitionOk && state.status === "pending" &&
          audit.values[1] === request.id && audit.values[2] === request.device &&
          audit.values[3] === request.actor && audit.values[5] === request.hash &&
          !state.audit.some((row) => row.id === request.id && row.actor === request.actor && row.hash === request.hash);
        if (auditOk && auditFails) throw new Error("synthetic_audit_failure");
        if (auditOk) state.audit.push({ id: request.id, actor: request.actor, action: "submitted", hash: request.hash });
        return [transitionOk, auditOk].map((changed) => ({ meta: { changes: changed ? 1 : 0 } }));
      } catch (error) {
        state.status = before.status;
        state.audit = before.audit;
        throw error;
      }
    },
  };
  return { db, state };
}

{
  const { db, state } = makeDb();
  const result = await commitWorkspaceDraft(db, request.device, request.actor, request.id, request.hash, request.now);
  assert.deepEqual(result, { ok: true, status: "pending" });
  assert.equal(state.status, "pending");
  assert.equal(state.audit.length, 1);
}

{
  const { db, state } = makeDb({ auditFails: true });
  await assert.rejects(() => commitWorkspaceDraft(db, request.device, request.actor, request.id, request.hash, request.now), /synthetic_audit_failure/);
  assert.equal(state.status, "draft");
  assert.equal(state.audit.length, 0);
}

{
  const { db, state } = makeDb({ status: "pending", existingAudit: true });
  const result = await commitWorkspaceDraft(db, request.device, request.actor, request.id, request.hash, request.now);
  assert.deepEqual(result, { ok: false, status: "expired_already_submitted_or_hash_mismatch" });
  assert.equal(state.status, "pending");
  assert.equal(state.audit.length, 1);
}

{
  const { db, state } = makeDb();
  const result = await commitWorkspaceDraft(db, request.device, request.actor, request.id, "b".repeat(64), request.now);
  assert.deepEqual(result, { ok: false, status: "expired_already_submitted_or_hash_mismatch" });
  assert.equal(state.status, "draft");
  assert.equal(state.audit.length, 0);
}

{
  const { db, state } = makeDb({ expiresAt: request.now });
  const result = await commitWorkspaceDraft(db, request.device, request.actor, request.id, request.hash, request.now);
  assert.deepEqual(result, { ok: false, status: "expired_already_submitted_or_hash_mismatch" });
  assert.equal(state.status, "draft");
  assert.equal(state.audit.length, 0);
}

console.log("5/5 PASS: workspace audit, expiry and pending transition share an atomic D1 batch");
