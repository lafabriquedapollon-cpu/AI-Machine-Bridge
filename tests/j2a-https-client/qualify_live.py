"""Interactive, synthetic qualification only. Key is never serialized."""
import hashlib
import secrets
from checkpoint_client import CheckpointClient, Hold
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

def main():
    tx = "fixture-" + secrets.token_hex(16)
    key = Ed25519PrivateKey.generate()
    print("TRANSACTION=" + tx, flush=True)
    print("CLIENT_PUBLIC_KEY=" + key.public_key().public_bytes(Encoding.Raw,PublicFormat.Raw).hex(), flush=True)
    print("No private key output or file. Send only the two lines through owner channel.", flush=True)
    origin = input("Exact qualification HTTPS origin from owner: ").strip()
    if not origin.endswith(".workers.dev"):
        raise Hold("expected dedicated workers.dev qualification origin")
    c = CheckpointClient(origin,tx,key)
    try:
        c.read()
    except Hold as exc:
        if str(exc)!="remote HOLD HTTP 503":
            raise
        print("Missing-state HOLD observed (HTTP 503; cause to verify via owner readback).",flush=True)
    else:
        raise Hold("unexpected initialized state")
    if input("Owner confirms explicit synthetic seed (type SEED-VERIFIED): ").strip()!="SEED-VERIFIED":
        raise Hold("owner seed confirmation missing")
    initial = {"transaction":tx,"count":0,"tip":"0"*64}
    if c.read()!=initial:
        raise Hold("unexpected seed")
    for wrong in (Ed25519PrivateKey.generate(),):
        try:
            CheckpointClient(origin,tx,wrong).read()
        except Hold as exc:
            if str(exc)!="remote HOLD HTTP 401":
                raise
        else:
            raise Hold("wrong key accepted")
    next_value = {"transaction":tx,"count":1,"tip":hashlib.sha256(b"synthetic qualification event").hexdigest()}
    if c.advance(initial,next_value)!=next_value or c.read()!=next_value:
        raise Hold("CAS readback mismatch")
    try:
        c.advance(initial,next_value)
    except Hold as exc:
        if str(exc)!="remote HOLD HTTP 409":
            raise
    else:
        raise Hold("stale CAS accepted")
    print("LIVE_CLIENT_PARTIAL_PASS: verified TLS, signed read/CAS, wrong key, stale CAS; owner must verify D1 independently, remaining live tests and park.",flush=True)

if __name__=="__main__":
    main()
