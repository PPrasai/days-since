"""Check that book/code/*.md explains every file under src/ and is not stale.

Each file needs a section headed `### src/<path>` followed by `<!-- sha: <12 hex> -->`,
the first 12 hex chars of the file's SHA-256. Exit 1 on any missing or stale section.
usage: python script/book_check.py [--list-missing]
"""
import hashlib, pathlib, re, subprocess, sys

root = pathlib.Path(__file__).resolve().parents[1]
SKIP = re.compile(r"(\.(png|jpg|jpeg|gif|ico|svg|woff2?|keep)$|^src/Gemfile\.lock$|^src/(log|tmp|storage)/|^src/config/contracts/)")
# src/config/contracts/ holds byte-copies of the contract schemas, written by script/contracts.py;
# the contracts in .aeom/contracts/ explain them and `contracts.py check` guards them.
files = [f for f in subprocess.run(["git", "ls-files", "src"], cwd=root, capture_output=True, text=True).stdout.split("\n")
         if f and not SKIP.search(f)]
sections = {}
for md in (root / "book" / "code").glob("*.md"):
    for m in re.finditer(r"^### (src/\S+)\s*\n<!-- sha: ([0-9a-f]{12}) -->", md.read_text(encoding="utf-8"), re.M):
        sections[m.group(1)] = m.group(2)
missing, stale = [], []
for f in files:
    sha = hashlib.sha256((root / f).read_bytes()).hexdigest()[:12]
    if f not in sections: missing.append(f)
    elif sections[f] != sha: stale.append(f)
print(f"book_check: {len(files)} files, {len(files) - len(missing) - len(stale)} explained, {len(missing)} missing, {len(stale)} stale")
for f in stale: print("  STALE  ", f)
if "--list-missing" in sys.argv:
    for f in missing: print("  MISSING", f)
sys.exit(1 if missing or stale else 0)
