"""Capture a real Kit OAuth token response as a fixture, with secrets redacted.

usage: python script/fixtures/capture_oauth.py <code|--bogus> [out]
Reads KIT_CLIENT_ID, KIT_CLIENT_SECRET, KIT_REDIRECT_URI from .env.
Access/refresh tokens are written to .env (KIT_TEST_ACCESS_TOKEN / KIT_TEST_REFRESH_TOKEN), never to the fixture.
"""
import json, re, sys, urllib.request, urllib.error, datetime, pathlib

root = pathlib.Path(__file__).resolve().parents[2]
env = dict(l.split("=", 1) for l in (root / ".env").read_text().splitlines() if "=" in l and not l.startswith("#"))
code = "bogus-code-for-fixture" if sys.argv[1] == "--bogus" else sys.argv[1]
out = sys.argv[2] if len(sys.argv) > 2 else ("fixtures/external/kit/oauth_token.invalid_grant.json" if sys.argv[1] == "--bogus" else "fixtures/external/kit/oauth_token.json")
req_body = {"client_id": env["KIT_CLIENT_ID"], "client_secret": env["KIT_CLIENT_SECRET"], "grant_type": "authorization_code",
            "code": code, "redirect_uri": env["KIT_REDIRECT_URI"]}
req = urllib.request.Request("https://api.kit.com/v4/oauth/token", data=json.dumps(req_body).encode(), method="POST",
                             headers={"Content-Type": "application/json"})
try:
    with urllib.request.urlopen(req, timeout=60) as r: status, raw = r.status, r.read()
except urllib.error.HTTPError as e: status, raw = e.code, e.read()
body = json.loads(raw)
keep = {}
for k in ("access_token", "refresh_token"):
    if isinstance(body.get(k), str):
        keep[k] = body[k]; body[k] = f"<redacted len={len(keep[k])}>"
if keep:
    text = (root / ".env").read_text()
    for k, v in keep.items():
        name = "KIT_TEST_" + k.upper()
        text = re.sub(rf"(?m)^{name}=.*\n?", "", text).rstrip("\n") + f"\n{name}={v}\n"
    (root / ".env").write_text(text, newline="\n")
red_req = dict(req_body, client_secret="<redacted>", code="<redacted>" if sys.argv[1] != "--bogus" else code)
rec = {"_capture": {"url": "https://api.kit.com/v4/oauth/token", "method": "POST",
                    "captured_at": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
                    "http_status": status, "source": "script/fixtures/capture_oauth.py (tokens and secret redacted)",
                    "request_body": red_req, "headers": {}}, "body": body}
(root / out).write_text(json.dumps(rec, indent=2) + "\n")
print(f"HTTP {status} -> {out}; keys: {sorted(body)}")
