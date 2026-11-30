"""Evaluator probe for CAP-003 webhook ingress against the running dev app (http://localhost:3000).
Reads KIT_WEBHOOK_SECRET from .env and never prints it. Every event id this probe creates starts with e7a1."""
import hmac, hashlib, http.client, json, time, uuid, threading, statistics, os

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
SECRET = None
for line in open(os.path.join(ROOT, ".env"), encoding="utf-8"):
    if line.startswith("KIT_WEBHOOK_SECRET="):
        SECRET = line.split("=", 1)[1].strip().strip('"').strip("'").encode()
assert SECRET, "no secret"
HOST, PORT = "localhost", 3000
results = []
ids_created = []


def eid():
    u = uuid.uuid4().hex
    return f"e7a1{u[4:8]}-{u[8:12]}-4{u[13:16]}-8{u[17:20]}-{u[20:32]}"


def did():
    return 990000000 + int(uuid.uuid4().int % 9000000)


def body(events, delivery=None):
    return json.dumps({"delivery_id": delivery or did(), "events": events}, separators=(",", ":")).encode()


def ev(i=None, typ="subscriber.created", track=True):
    i = i or eid()
    if track:
        ids_created.append(i)
    return {"id": i, "data": {"subscriber": {"id": 4412206103, "state": "active", "fields": {},
            "created_at": "2026-11-29T14:10:58Z", "first_name": "EvalLeakName",
            "email_address": "evalleak@example.com"}},
            "type": typ, "created": "2026-11-29T14:10:59Z"}


def sig(raw, t=None, secret=None):
    secret = secret or SECRET
    t = int(time.time()) if t is None else t
    return f"t={t},v1=" + hmac.new(secret, f"{t}.".encode() + raw, hashlib.sha256).hexdigest()


def post(raw, signature="AUTO", method="POST", ctype="application/json", delivery="19473722"):
    c = http.client.HTTPConnection(HOST, PORT, timeout=60)
    h = {"User-Agent": "Kit-Webhooks/2.0", "X-Kit-Delivery": delivery}
    if ctype is not None:
        h["Content-Type"] = ctype
    if signature == "AUTO":
        signature = sig(raw)
    if signature is not None:
        h["X-Kit-Signature"] = signature
    t0 = time.perf_counter()
    c.request(method, "/webhooks/kit", body=raw, headers=h)
    r = c.getresponse()
    data = r.read()
    dt = time.perf_counter() - t0
    c.close()
    return r.status, data.decode("utf-8", "replace")[:300], dt


def record(ok, name, st, b, dt):
    results.append((ok, name, st, b, round(dt * 1000, 1)))
    print(("PASS" if ok else "FAIL"), "|", name, "->", st, str(b)[:160], f"{dt*1000:.1f}ms", flush=True)
    return ok


def check(name, got, want_status, want=None):
    st, b, dt = got
    ok = st == want_status
    if ok and want is not None:
        try:
            ok = json.loads(b) == want
        except Exception:
            ok = False
    return record(ok, name, st, b, dt)


# --- valid and duplicates -------------------------------------------------------------------------
e1 = eid()
raw1 = body([ev(e1)])
check("valid 1-event delivery", post(raw1), 200, {"received": 1, "duplicates": 0})
check("same delivery again (fresh t)", post(raw1), 200, {"received": 0, "duplicates": 1})
check("same delivery, t 5 s old", post(raw1, sig(raw1, int(time.time()) - 5)), 200, {"received": 0, "duplicates": 1})
check("same event id, different delivery_id", post(body([ev(e1, track=False)])), 200, {"received": 0, "duplicates": 1})
e2 = eid()
st, b, dt = post(body([ev(e2), ev(e2, track=False)]))
record(st == 200 and json.loads(b).get("received") == 1, "one delivery with the same event twice (received must be 1)", st, b, dt)
check("mixed seen + new", post(body([ev(e1, track=False), ev()])), 200, {"received": 1, "duplicates": 1})
check("unknown event type is recorded", post(body([ev(typ="subscriber.unsubscribed")])), 200, {"received": 1, "duplicates": 0})
check("tag_added recorded", post(body([ev(typ="subscriber.tag_added")])), 200, {"received": 1, "duplicates": 0})

# --- stale and signature --------------------------------------------------------------------------
for off in (301, -301, 3600, -86400):
    r = body([ev(track=False)])
    check(f"stale: t offset {-off:+d} s", post(r, sig(r, int(time.time()) - off)), 401, {"error": "stale"})
r = body([ev()])
check("t 295 s old still accepted", post(r, sig(r, int(time.time()) - 295)), 200, {"received": 1, "duplicates": 0})
r = body([ev()])
check("t 295 s in future still accepted", post(r, sig(r, int(time.time()) + 295)), 200, {"received": 1, "duplicates": 0})
check("replay of valid delivery signed 301 s ago", post(raw1, sig(raw1, int(time.time()) - 301)), 401, {"error": "stale"})
r = body([ev(track=False)])
s = sig(r)
check("tampered body (1 byte)", post(r.replace(b"4412206103", b"4412206104"), s), 401, {"error": "bad_signature"})
t_now = int(s[2:12])
check("tampered t (-1 s)", post(r, s.replace(f"t={t_now}", f"t={t_now-1}")), 401, {"error": "bad_signature"})
check("wrong secret", post(r, sig(r, secret=b"wrong_secret_value")), 401, {"error": "bad_signature"})
check("HMAC over raw body only (no t.)", post(r, f"t={t_now},v1=" + hmac.new(SECRET, r, hashlib.sha256).hexdigest()), 401, {"error": "bad_signature"})
check("missing X-Kit-Signature", post(r, None), 401, {"error": "bad_signature"})
now = int(time.time())
garbled = ["garbage", "", "t=,v1=", f"t={now}", "v1=" + "a" * 64, f"t={now},v1=" + "g" * 64, s.upper(),
           s + ",v1=" + "0" * 64, " " + s, s + " ", f"t={now}.5,v1=" + "a" * 64, f"t=-{now},v1=" + "a" * 64,
           f"v1={s.split('v1=')[1]},t={now}", s[:-1], s + "0"]
for g in garbled:
    check(f"garbled header {g[:30]!r}", post(r, g), 401, {"error": "bad_signature"})

# --- malformed with valid signature ---------------------------------------------------------------
bad_utf = body([ev(track=False)]).replace(b"EvalLeakName", b"Eval\xc3\x28Name")
malformed = [
    ("not JSON", b"{not json"), ("JSON scalar 1", b"1"), ("JSON null", b"null"), ("JSON string", b'"x"'),
    ("JSON true", b"true"), ("JSON array", b"[]"), ("empty body", b""), ("empty object", b"{}"),
    ("invalid UTF-8 in id", b'{"delivery_id":1,"events":[{"id":"\xff\xfe"}]}'),
    ("invalid UTF-8 in a name, otherwise valid", bad_utf),
    ("events empty", body([])), ("101 events", body([ev(track=False) for _ in range(101)])),
    ("event id not uuid", body([dict(ev(track=False), id="123")])),
    ("subscriber id string", body([dict(ev(track=False), data={"subscriber": {"id": "4412"}})])),
    ("delivery_id string", json.dumps({"delivery_id": "1", "events": [ev(track=False)]}).encode()),
    ("delivery_id missing", json.dumps({"events": [ev(track=False)]}).encode()),
    ("event missing type", json.dumps({"delivery_id": 1, "events": [{"id": eid(), "created": "x", "data": {}}]}).encode()),
    ("data not object", json.dumps({"delivery_id": 1, "events": [{"id": eid(), "type": "a", "created": "x", "data": []}]}).encode()),
    ("uppercase uuid", body([ev(eid().upper(), track=False)])),
    ("deeply nested JSON", b'{"delivery_id":1,"events":' + b"[" * 5000 + b"]" * 5000 + b"}"),
    ("NaN literal", b'{"delivery_id":NaN,"events":[]}'),
    ("trailing garbage after JSON", body([ev(track=False)]) + b"xyz"),
    ("delivery_id float", json.dumps({"delivery_id": 1.5, "events": [ev(track=False)]}).encode()),
    ("events object not array", json.dumps({"delivery_id": 1, "events": {"0": ev(track=False)}}).encode()),
]
for name, raw in malformed:
    check(f"signed malformed: {name}", post(raw), 400, {"error": "malformed"})

# --- size -----------------------------------------------------------------------------------------
base = body([ev(track=False)])
big = base[:-1] + b',"pad":"' + b"a" * (1024 * 1024) + b'"}'
check("signed >1 MiB body", post(big), 413, {"error": "too_large"})
check("unsigned >1 MiB body", post(big, None), 413, {"error": "too_large"})
head = b'{"delivery_id":1,"events":[],"p":"'
exact = head + b"a" * (1024 * 1024 - len(head) - 2) + b'"}'
assert len(exact) == 1024 * 1024
check("exactly 1 MiB, signed, schema-invalid -> 400 (not 413)", post(exact), 400, {"error": "malformed"})
over = head + b"a" * (1024 * 1024 + 1 - len(head) - 2) + b'"}'
check("1 MiB + 1 byte, signed -> 413", post(over), 413, {"error": "too_large"})


def chunked_big():
    c = http.client.HTTPConnection(HOST, PORT, timeout=60)
    c.putrequest("POST", "/webhooks/kit")
    c.putheader("Content-Type", "application/json")
    c.putheader("Transfer-Encoding", "chunked")
    c.putheader("X-Kit-Signature", sig(big))
    c.putheader("X-Kit-Delivery", "1")
    c.endheaders()
    t0 = time.perf_counter()
    for i in range(0, len(big), 65536):
        ch = big[i:i + 65536]
        c.send(b"%x\r\n" % len(ch) + ch + b"\r\n")
    c.send(b"0\r\n\r\n")
    r = c.getresponse()
    d = r.read()
    return r.status, d.decode("utf-8", "replace")[:300], time.perf_counter() - t0


try:
    check("chunked >1 MiB (no Content-Length)", chunked_big(), 413, {"error": "too_large"})
except Exception as ex:
    record(False, "chunked >1 MiB (no Content-Length)", "EXC", repr(ex), 0)

# --- verbs and content types ----------------------------------------------------------------------
for m in ["GET", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]:
    st, b, dt = post(b"" if m in ("GET", "HEAD", "OPTIONS", "DELETE") else base, None, method=m)
    record(st in (404, 405), f"{m} /webhooks/kit -> 404/405, not 5xx", st, b[:80], dt)
for ct in ["text/plain", "application/x-www-form-urlencoded", "multipart/form-data; boundary=x",
           "application/xml", None, "application/json; charset=utf-8"]:
    check(f"valid delivery, Content-Type {ct}", post(body([ev()]), ctype=ct), 200, {"received": 1, "duplicates": 0})
check("valid delivery, garbage X-Kit-Delivery header", post(body([ev()]), delivery="<script>INJECT"), 200, {"received": 1, "duplicates": 0})
check("valid delivery after all the errors still 200", post(body([ev()])), 200, {"received": 1, "duplicates": 0})

# --- concurrency ----------------------------------------------------------------------------------
ec = eid()
rc = body([ev(ec)])
sc = sig(rc)
out = []
bar = threading.Barrier(10)


def worker():
    bar.wait()
    out.append(post(rc, sc))


ths = [threading.Thread(target=worker) for _ in range(10)]
[t.start() for t in ths]
[t.join() for t in ths]
sts = [o[0] for o in out]
bodies = [json.loads(o[1]) if o[0] == 200 else o[1] for o in out]
rec = sum(b["received"] for b in bodies if isinstance(b, dict))
record(sts.count(200) == 10 and rec == 1, "10 simultaneous identical deliveries: all 200, exactly one received", str(sts), str(bodies), 0)

pool = [eid() for _ in range(5)]
ids_created.extend(pool)
out2 = []
bar2 = threading.Barrier(8)


def worker2(k):
    r_ = body([ev(pool[(k + j) % 5], track=False) for j in range(3)])
    bar2.wait()
    out2.append(post(r_))


ths = [threading.Thread(target=worker2, args=(k,)) for k in range(8)]
[t.start() for t in ths]
[t.join() for t in ths]
bodies2 = [json.loads(o[1]) if o[0] == 200 else o for o in out2]
dicts = [b for b in bodies2 if isinstance(b, dict)]
rec2 = sum(b["received"] for b in dicts)
tot2 = sum(b["received"] + b["duplicates"] for b in dicts)
record(len(dicts) == 8 and rec2 == 5 and tot2 == 24, "8 concurrent overlapping deliveries over 5 ids: received total 5", str([o[0] for o in out2]), str(bodies2), 0)

# --- latency: 50 deliveries x 100 events -----------------------------------------------------------
lat = []
bad = 0
for k in range(50):
    evs = [ev() for _ in range(100)]
    st, b, dt = post(body(evs))
    lat.append(dt)
    if st != 200 or json.loads(b) != {"received": 100, "duplicates": 0}:
        bad += 1
        record(False, f"100-event delivery #{k}", st, b, dt)
lat.sort()
p95 = lat[int(round(0.95 * len(lat))) - 1]
name = f"50 x 100-event deliveries: {50-bad}/50 ok, p50 {statistics.median(lat)*1000:.0f} ms, p95 {p95*1000:.0f} ms, max {max(lat)*1000:.0f} ms"
record(bad == 0 and p95 < 1.0 and max(lat) < 10, name, "", "", 0)
evs = [ev() for _ in range(100)]
rb = body(evs)
post(rb)
check("100-event delivery replayed -> 100 duplicates", post(rb), 200, {"received": 0, "duplicates": 100})

json.dump({"ids": ids_created}, open(os.path.join(HERE, "ids.json"), "w"))
fails = [r_ for r_ in results if not r_[0]]
print(f"\nTOTAL {len(results)} probes, {len(fails)} failed; {len(set(ids_created))} distinct event ids expected stored")
for f in fails:
    print("  FAILED:", f)
