import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { validateWorkspaceReadResult } from "../src/workspace-read-result-contract.mjs";

const filename = "AIMB_AUTONOMY_PROOF_20261221.txt";
const content = "AI Machine Bridge autonomy verification\nScope: hash-bound create-only Workspace write\nDate: 2026-12-21\n";
const digest = createHash("sha256").update(content, "utf8").digest("hex");
const valid = { ok: true, filename, content, size_bytes: 103, file_sha256: digest };

assert.deepEqual(await validateWorkspaceReadResult(valid, filename), valid,
  "accepts the exact five-field payload returned by the Windows reader");
assert.equal(await validateWorkspaceReadResult({ ...valid, file_sha256: undefined }, filename), null,
  "rejects a missing file hash");
assert.equal(await validateWorkspaceReadResult({ ...valid, file_sha256: "bad" }, filename), null,
  "rejects a malformed file hash");
assert.equal(await validateWorkspaceReadResult({ ...valid, filename: "other.txt" }, filename), null,
  "rejects a filename mismatch");
assert.equal(await validateWorkspaceReadResult({ ...valid, extra: true }, filename), null,
  "rejects unexpected payload fields");
assert.equal(await validateWorkspaceReadResult({ ...valid, content: "é".repeat(4097) }, filename), null,
  "rejects UTF-8 content above the 8 KiB read bound");
assert.equal(await validateWorkspaceReadResult({ ...valid, size_bytes: 102 }, filename), null,
  "rejects an incorrect byte count");
assert.equal(await validateWorkspaceReadResult({ ...valid, content: content + "x" }, filename), null,
  "rejects content that does not match the returned file hash");

console.log("8/8 PASS: Workspace read result byte count and SHA-256 match content");
