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

function makeDb({ auditFails = false, status = "draft" } = {}) {
  const state = { status, audit: [], batches: 0 };
  const db = {
    prepare(sql) {
      const statement = { sql, values: [], bind(...values) { this.values = values; return this; } };
      return statement;
    },
    async batch(statements) {
      state.batches += 1;
      const before = structuredClone(state);
      try {
        assert.equal(statements.length, 3);
        const [transition, audit, publish] = statements;
        const transitionOk = state.status === "draft" &&
          transition.values[0] === request.id && transition.values[1] === request.device &&
          transition.values[2] === request.actor && transition.values[4] === request.hash;
        if (transitionOk) state.status = "submitting";
        const auditOk = state.status === "submitting" &&
          audit.values[1] === request.id && audit.values[2] === request.device &&
          audit.values[3] === request.actor && audit.values[5] === request.hash;
        if (auditOk && auditFails) throw new Error("synthetic_audit_failure");
        if (auditOk) state.audit.push({ id: request.id, actor: request.actor, action: "submitted", hash: request.hash });
        const publishOk = state.status === "submitting" &&
          publish.values[0] === request.id && publish.values[1] === request.device &&
          publish.values[2] === request.actor && publish.values[4] === request.hash &&
          state.audit.some((row) => row.id === request.id && row.actor === request.actor && row.hash === request.hash);
        if (publishOk) state.status = "pending";
        return [transitionOk, auditOk, publishOk].map((changed) => ({ meta: { changes: changed ? 1 : 0 } }));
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
  const { db, state } = makeDb({ status: "pending" });
  const result = await commitWorkspaceDraft(db, request.device, request.actor, request.id, request.hash, request.now);
  assert.deepEqual(result, { ok: false, status: "expired_already_submitted_or_hash_mismatch" });
  assert.equal(state.status, "pending");
  assert.equal(state.audit.length, 0);
}

{
  const { db, state } = makeDb();
  const result = await commitWorkspaceDraft(db, request.device, request.actor, request.id, "b".repeat(64), request.now);
  assert.deepEqual(result, { ok: false, status: "expired_already_submitted_or_hash_mismatch" });
  assert.equal(state.status, "draft");
  assert.equal(state.audit.length, 0);
}

console.log("4/4 PASS: workspace audit and pending transition share an atomic D1 batch");
