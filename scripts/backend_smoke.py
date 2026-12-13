#!/usr/bin/env python3
"""End-to-end smoke test of the Picasa backend (Supabase Edge Functions).

Checks: AI keys are configured, the cloud library round trip works, and a
shared album link downloads as a valid zip. Cleans up what it creates.
Uses only the public anon key; no secrets needed.
"""
import base64
import io
import json
import os
import struct
import sys
import urllib.error
import urllib.request
import uuid
import zipfile
import zlib

BASE = os.environ.get("SUPABASE_URL", "https://qxicmbqqyedtggaowvrr.supabase.co")
ANON = os.environ["SUPABASE_ANON_KEY"]
API = f"{BASE}/functions/v1/picasa-api"


def call(body):
    req = urllib.request.Request(API, data=json.dumps(body).encode(), method="POST", headers={
        "Content-Type": "application/json", "Authorization": f"Bearer {ANON}", "apikey": ANON,
    })
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def tiny_png():
    """A valid 2x2 PNG (the API accepts PNG or JPEG)."""
    raw = b"".join(b"\x00" + b"\x80\x40\x40" * 2 for _ in range(2))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 2, 2, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def check(cond, msg):
    print(("PASS " if cond else "FAIL ") + msg)
    if not cond:
        sys.exit(1)


status, health = call({"action": "health"})
check(status == 200 and health.get("ok"), f"health endpoint responds ({status})")
check(health.get("openai") is True, "OpenAI key configured on the server")
check(health.get("replicate") is True, "Replicate key configured on the server")

status, j = call({"action": "process", "device_id": "bad", "tool": "restore", "image_base64": "x"})
check(status == 400, "rejects bad device ids")

status, acct = call({"action": "register"})
check(status == 200 and acct.get("account_id") and acct.get("secret"), "registers an anonymous cloud account")
auth = {"account_id": acct["account_id"], "secret": acct["secret"]}

status, j = call({"action": "library", "account_id": acct["account_id"], "secret": "wrong-secret-wrong-secret"})
check(status == 401, "rejects a wrong secret")

photo_id = str(uuid.uuid4())
album_id = str(uuid.uuid4())
png = tiny_png()
status, j = call({**auth, "action": "photo_upload", "photo_id": photo_id, "image_base64": base64.b64encode(png).decode(),
                  "meta": {"title": "Smoke test", "story": "CI check", "people": ["Tester"]}})
check(status == 200, f"uploads a photo ({status} {j})")
status, j = call({**auth, "action": "album_upsert", "album_id": album_id, "name": "CI Album", "photo_ids": [photo_id]})
check(status == 200, "saves an album")
status, lib = call({**auth, "action": "library"})
check(status == 200 and len(lib["photos"]) == 1 and lib["photos"][0]["title"] == "Smoke test", "library lists the photo")

status, share = call({**auth, "action": "album_share", "album_id": album_id})
check(status == 200 and share.get("url"), "creates a public share link")
with urllib.request.urlopen(share["url"], timeout=60) as r:
    data = r.read()
    ctype = r.headers.get("Content-Type")
check(ctype == "application/zip", f"share link serves a zip ({ctype})")
z = zipfile.ZipFile(io.BytesIO(data))
check(z.testzip() is None, "zip is valid")
names = z.namelist()
check(any(n.endswith(".png") for n in names) and any(n.endswith("Stories.txt") for n in names), f"zip has photo + stories {names}")
check(z.read([n for n in names if n.endswith(".png")][0]) == png, "photo bytes round-trip intact")

with urllib.request.urlopen(share["url"] + ".json", timeout=60) as r:
    listing = json.loads(r.read())
check(listing["name"] == "CI Album" and len(listing["photos"]) == 1, "shared album JSON listing works")

call({**auth, "action": "album_unshare", "album_id": album_id})
try:
    urllib.request.urlopen(share["url"], timeout=30)
    check(False, "unshared link should stop working")
except urllib.error.HTTPError as e:
    check(e.code == 404, "unshared link returns 404")

call({**auth, "action": "album_delete", "album_id": album_id})
call({**auth, "action": "photo_delete", "photo_id": photo_id})
status, lib = call({**auth, "action": "library"})
check(status == 200 and len(lib["photos"]) == 0, "cleanup removed the test photo")
print("Backend smoke test passed")
