#!/usr/bin/env python3
"""Validate the Days Since contracts from their published text, and keep the
app's copy of the schemas in sync with it.

Every contract in .aeom/contracts/CON-days-since-*.md marks its normative JSON
blocks with an HTML comment on the line before the fence:

    <!-- schema: NAME -->        a JSON Schema (draft 2020-12)
    <!-- cases -->               a JSON list of test cases for the schemas

A case is {"schema": NAME, "file": "fixtures/...json", "pointer": "/body"}
or {"schema": NAME, "instance": {...}}, plus "expect": "valid" | "invalid"
and, for invalid cases, "path": the JSON path the error must point at.

Usage:
    python script/contracts.py validate   # compile schemas, run every case
    python script/contracts.py write      # write src/config/contracts/*.json (+ endpoints.json)
    python script/contracts.py check      # fail if src/config/contracts drifted
"""
import json
import re
import sys
from pathlib import Path

from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parent.parent
CONTRACTS = sorted((ROOT / ".aeom" / "contracts").glob("CON-days-since-*.md"))
OUT = ROOT / "src" / "config" / "contracts"
BLOCK = re.compile(r"<!--\s*(schema:\s*([A-Z0-9_]+)|cases)\s*-->\s*\n```json\n(.*?)\n```", re.S)


def load():
    schemas, cases = {}, []
    for path in CONTRACTS:
        doc = path.stem
        for m in BLOCK.finditer(path.read_text(encoding="utf-8")):
            body = json.loads(m.group(3))
            if m.group(2):
                name = m.group(2)
                if name in schemas:
                    sys.exit(f"FAIL: schema {name} defined twice")
                schemas[name] = (doc, body)
            else:
                cases += [dict(c, _doc=doc) for c in body]
    return schemas, cases


def pointer(obj, ptr):
    for part in [p for p in ptr.split("/") if p]:
        obj = obj[int(part)] if isinstance(obj, list) else obj[part]
    return obj


def instance_of(case):
    if "instance" in case:
        return case["instance"]
    data = json.loads((ROOT / case["file"]).read_text(encoding="utf-8"))
    value = pointer(data, case.get("pointer", "/body"))
    return json.loads(value) if case.get("parse_json") else value


def validate():
    schemas, cases = load()
    bad = 0
    for name, (doc, schema) in schemas.items():
        Draft202012Validator.check_schema(schema)
    print(f"OK: {len(schemas)} schema(s) compile")
    used = set()
    for c in cases:
        if c["schema"] not in schemas:
            print(f"FAIL [{c['_doc']}] case names unknown schema {c['schema']}")
            bad += 1
            continue
        used.add(c["schema"])
        errors = list(Draft202012Validator(schemas[c["schema"]][1]).iter_errors(instance_of(c)))
        label = c.get("file") or c.get("label", "inline")
        if c["expect"] == "valid":
            ok = not errors
            detail = "; ".join(f"{e.json_path}: {e.message}" for e in errors[:3])
        else:
            paths = [e.json_path for e in errors]
            ok = c["path"] in paths
            detail = f"errors at {paths}"
        print(f"{'PASS' if ok else 'FAIL'} [{c['_doc']}] {c['schema']} {c['expect']} {label} {'' if ok else detail}")
        bad += 0 if ok else 1
    unused = set(schemas) - used
    for name in sorted(unused):
        print(f"FAIL schema {name} has no case")
        bad += 1
    print(f"RESULT: {'PASS' if not bad else 'FAIL'} ({len(cases)} cases, {bad} failed)")
    return 1 if bad else 0


def rendered():
    schemas, _ = load()
    out = {f"{name.lower()}.schema.json": json.dumps(dict(schema, **{"x-source": doc}), indent=2) + "\n"
           for name, (doc, schema) in sorted(schemas.items())}
    # Endpoint id -> schema name, from external_deps.json, so specs inside the
    # container (which only sees src/) can check the manifest's endpoint ids.
    deps = json.loads((ROOT / ".aeom" / "external_deps.json").read_text(encoding="utf-8"))
    endpoints = {e["id"]: {"method": e["method"], "path": e["path"], "schema": e["schema"].split("#")[-1]}
                 for svc in deps["services"] for e in svc["endpoints"]}
    out["endpoints.json"] = json.dumps(endpoints, indent=2, sort_keys=True) + "\n"
    return out


def generated():
    return list(OUT.glob("*.schema.json")) + list(OUT.glob("endpoints.json")) if OUT.exists() else []


def write():
    OUT.mkdir(parents=True, exist_ok=True)
    for f in generated():
        f.unlink()
    for name, text in rendered().items():
        (OUT / name).write_text(text, encoding="utf-8", newline="\n")
    print(f"OK: wrote {len(rendered())} schema file(s) to {OUT.relative_to(ROOT)}")
    return 0


def check():
    want = rendered()
    have = {f.name: f.read_text(encoding="utf-8") for f in generated()}
    drift = sorted(n for n in set(want) | set(have) if want.get(n) != have.get(n))
    for n in drift:
        print(f"DRIFT: src/config/contracts/{n} differs from the published contract")
    print("RESULT: PASS" if not drift else "RESULT: FAIL (run: python script/contracts.py write)")
    return 1 if drift else 0


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "validate"
    sys.exit({"validate": validate, "write": write, "check": check}[cmd]())
