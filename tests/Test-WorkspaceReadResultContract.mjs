import assert from "node:assert/strict";
import { validateWorkspaceReadResult } from "../src/workspace-read-result-contract.mjs";

const filename = "AIMB_AUTONOMY_PROOF_20261221.txt";
const content = "AI Machine Bridge autonomy verification\nScope: hash-bound create-only Workspace write\nDate: 2026-12-21\n";
const valid = { ok: true, filename, content, size_bytes: 103, file_sha256: "a".repeat(64) };

assert.deepEqual(validateWorkspaceReadResult(valid, filename), valid,
  "accepts the exact five-field payload returned by the Windows reader");
assert.equal(validateWorkspaceReadResult({ ...valid, file_sha256: undefined }, filename), null,
  "rejects a missing file hash");
assert.equal(validateWorkspaceReadResult({ ...valid, file_sha256: "bad" }, filename), null,
  "rejects a malformed file hash");
assert.equal(validateWorkspaceReadResult({ ...valid, filename: "other.txt" }, filename), null,
  "rejects a filename mismatch");
assert.equal(validateWorkspaceReadResult({ ...valid, extra: true }, filename), null,
  "rejects unexpected payload fields");
assert.equal(validateWorkspaceReadResult({ ...valid, content: "é".repeat(4097) }, filename), null,
  "rejects UTF-8 content above the 8 KiB read bound");

console.log("6/6 PASS: Workspace read result matches the Windows agent payload");
