"""Candidate V2: documentary comparison only. No native collection or installation."""
import argparse
import hashlib
import json
import re
from pathlib import Path

PACKAGE = "c9d6c60d3fa368bb421c99523425554e93aec131b1e8e9ea0b52ce6c26b39b05"
PINS = {
    "reference": (96855, "37060fb0481a4e89693487b939b8525799daa335c9ca94b716a3e73b14256211"),
    "mapping": (18441, "4dc0f20b2f63909f35acf46f9cb45a1db1211a17b2e02918cf2aad0c1314598f"),
    "binding": (4405, "ba479529478c7fb54bd82254318bc5f715958e9213cc040d9ba78e784de1f441"),
    "proof": (21356, "e3aac7356337c518c219a364cbdb43ffa83e751263731aebfa9b169f6e859ba4"),
}
SLOTS = [f"file-{i:02}" for i in range(1, 34)] + ["dependency-01"] + [f"task-{i:02}" for i in range(1, 7)]
PREFIX = {"file-09", "file-13", "file-31"}
META = {"size", "sha256", "attributes", "access", "owner", "group", "sacl"}

def require(condition, reason):
    if not condition:
        raise ValueError(reason)

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def pairs(items):
    out = {}
    for k, v in items:
        require(k not in out, "duplicate_json_key")
        out[k] = v
    return out

def constant(_):
    raise ValueError("nonfinite_json")

def decode(raw):
    return json.loads(raw.decode("utf-8"), object_pairs_hook=pairs, parse_constant=constant)

def exact(obj, keys):
    return type(obj) is dict and set(obj) == set(keys)

def hex64(s):
    return type(s) is str and re.fullmatch(r"[a-f0-9]{64}", s) is not None

def sid(s):
    return type(s) is str and len(s) <= 184 and re.fullmatch(r"S-1-(?:[0-9]+-){1,14}[0-9]+", s) is not None

def bounded(s):
    return type(s) is str and 0 < len(s) <= 16384

def metadata(e):
    return (type(e["size"]) is int and 0 <= e["size"] <= 1048576
            and hex64(e["sha256"]) and type(e["attributes"]) is int
            and 0 <= e["attributes"] <= 0xffffffff
            and bounded(e["access"]) and sid(e["owner"]) and sid(e["group"])
            and e["sacl"] is None)

def load_exact(path, pin):
    size, digest = pin
    with Path(path).open("rb") as f:
        raw = f.read(size + 1)
    require(len(raw) == size and sha(raw) == digest, "document_pin_mismatch")
    return raw

def compare(mapping, binding, proof, pins, package):
    # Pure structural comparison. The CLI independently enforces the real byte pins.
    ref, mhash, bhash = (pins[k][1] for k in ("reference", "mapping", "binding"))
    require(exact(mapping, {"referenceSha256", "entries"}) and mapping["referenceSha256"] == ref, "mapping_root")
    require(exact(binding, {"schema", "referenceSha256", "agentRoot", "entries"})
            and binding["schema"] == "aimb-id-location-binding/v1"
            and binding["referenceSha256"] == ref and bounded(binding["agentRoot"]), "binding_root")
    require(exact(proof, {"schema", "packageSha256", "referenceSha256", "mappingSha256", "bindingSha256", "entries"})
            and proof["schema"] == "J2A-V1-EVIDENCE-REVIEW-1"
            and proof["packageSha256"] == package and proof["referenceSha256"] == ref
            and proof["mappingSha256"] == mhash and proof["bindingSha256"] == bhash, "proof_root")
    require(all(type(d["entries"]) is list and len(d["entries"]) == 40 for d in (mapping, binding, proof)), "slot_count")
    seen = set()
    counts = {"whole-file": 0, "historical-prefix": 0, "scheduler-xml-utf8": 0}
    for i, (m, b, p) in enumerate(zip(mapping["entries"], binding["entries"], proof["entries"])):
        slot = SLOTS[i]
        kind = "agent-file" if i < 33 else "external-dependency" if i == 33 else "task-xml"
        rep = "scheduler-xml-utf8" if kind == "task-xml" else "historical-prefix" if slot in PREFIX else "whole-file"
        require(exact(m, META | {"id", "kind", "name"}) and exact(b, {"id", "kind", "location"})
                and exact(p, META | {"id", "kind", "location", "representation"}), f"{slot}:shape")
        require(all(e["id"] == slot and e["kind"] == kind for e in (m, b, p)), f"{slot}:identity")
        require(type(m["name"]) is str and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,127}", m["name"]) is not None
                and not m["name"].endswith(".") and not re.match(r"^(con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\.|$)", m["name"], re.I), f"{slot}:name")
        identity = (kind, m["name"].lower())
        require(identity not in seen, f"{slot}:duplicate_label")
        seen.add(identity)
        keys = {"relativePath"} if kind == "agent-file" else {"absolutePath"} if kind == "external-dependency" else {"schedulerPath", "taskFilePath"}
        require(exact(b["location"], keys) and all(bounded(v) for v in b["location"].values())
                and exact(p["location"], keys) and all(type(v) is str for v in p["location"].values())
                and p["location"] == b["location"], f"{slot}:location")
        require(p["representation"] == rep, f"{slot}:representation")
        require(metadata(m) and metadata(p), f"{slot}:metadata_type")
        require(m["size"] != 0 or (kind == "agent-file" and m["sha256"] == sha(b"")), f"{slot}:empty_pin")
        require(all(p[k] == m[k] for k in META), f"{slot}:metadata_mismatch")
        counts[rep] += 1
    require(counts == {"whole-file": 31, "historical-prefix": 3, "scheduler-xml-utf8": 6}, "representation_count")
    return {"result": "PASS_DOCUMENTARY_COMPARISON_ONLY", "comparator": "V2_CANDIDATE",
            "slots": 40, "immutable_files": 31, "scheduler_exports": 6, "journal_prefixes": 3,
            "native_evidence_verified": False, "physical_admission": False,
            "checkpoint_independence_verified": False, "sacl_observed": False,
            "preimage_restore_verified": False, "freshness_verified": False}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for k in PINS:
        parser.add_argument("--" + k, required=True)
    parser.add_argument("--proof-sha256", required=True)
    args = parser.parse_args()
    try:
        require(args.proof_sha256 == PINS["proof"][1], "unapproved_proof_pin")
        docs = {k: load_exact(getattr(args, k), pin) for k, pin in PINS.items()}
        result = compare(decode(docs["mapping"]), decode(docs["binding"]), decode(docs["proof"]), PINS, PACKAGE)
        result["pins"] = {k: sha(raw) for k, raw in docs.items()}
        print(json.dumps(result, sort_keys=True))
        return 0
    except (OSError, ValueError, TypeError, KeyError, RecursionError, UnicodeError):
        # Do not leak paths or document contents.
        print(json.dumps({"result": "HOLD_DOCUMENTARY_COMPARISON", "comparator": "V2_CANDIDATE"}))
        return 2

if __name__ == "__main__":
    raise SystemExit(main())
