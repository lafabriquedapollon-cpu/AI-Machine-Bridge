import assert from "node:assert/strict";
import { PUBLIC_BRIDGE_HEALTH } from "../src/bridge-health-contract.mjs";

assert.equal(PUBLIC_BRIDGE_HEALTH.mode, "bounded_capabilities");
assert.ok(PUBLIC_BRIDGE_HEALTH.allowed_actions.includes("prepare_workspace_create"));
assert.ok(PUBLIC_BRIDGE_HEALTH.allowed_actions.includes("commit_workspace_create"));
assert.equal(PUBLIC_BRIDGE_HEALTH.workspace_write, "explicit_hash_bound_create_only");
assert.equal(PUBLIC_BRIDGE_HEALTH.workspace_overwrite, false);
assert.equal(PUBLIC_BRIDGE_HEALTH.workspace_create_max_bytes, 4096);
assert.equal(PUBLIC_BRIDGE_HEALTH.remote_shell, false);
assert.equal(PUBLIC_BRIDGE_HEALTH.admin_execution, false);
assert.equal(PUBLIC_BRIDGE_HEALTH.playwright, false);
assert.equal(PUBLIC_BRIDGE_HEALTH.project_access, "separate_owner_allowlist");

console.log("10/10 PASS: public health capability and safety contract");
