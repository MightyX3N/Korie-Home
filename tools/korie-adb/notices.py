"""Writes the licences of every crate korie-adb is built from, from each crate's own licence files.

    python3 tools/korie-adb/notices.py > korie-adb-NOTICES.txt

Run after `cargo build` (the crates' sources are then on disk). Only crates that end up in the
program are listed (build tools and test-only crates are left out).
"""
import json
import os
import subprocess
import sys

here = os.path.dirname(os.path.abspath(__file__))
meta = json.loads(subprocess.check_output(["cargo", "metadata", "--format-version", "1"], cwd=here))

# Normal (not build or dev) dependencies reachable from korie-adb, for the platform being built.
nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
packages = {p["id"]: p for p in meta["packages"]}
root = meta["resolve"]["root"]
keep, todo = set(), [root]
while todo:
    i = todo.pop()
    if i in keep:
        continue
    keep.add(i)
    for d in nodes[i]["deps"]:
        if any(k["kind"] is None for k in d["dep_kinds"]):
            todo.append(d["pkg"])

# UTF-8 everywhere (Windows' console encoding can't write every author's name).
sys.stdout.reconfigure(encoding="utf-8")
out = sys.stdout
out.write("korie-adb is built from these crates. Their licences follow, as each crate ships them.\n\n")
for i in sorted(keep, key=lambda i: packages[i]["name"]):
    p = packages[i]
    if i == root:
        continue
    out.write("=" * 78 + "\n")
    out.write(f"{p['name']} {p['version']} — {p.get('license') or 'see below'}\n")
    if p.get("repository"):
        out.write(p["repository"] + "\n")
    folder = os.path.dirname(p["manifest_path"])
    files = sorted(f for f in os.listdir(folder) if f.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "COPYRIGHT")))
    if p.get("license_file"):
        files = sorted(set(files) | {p["license_file"]})
    for f in files:
        path = os.path.join(folder, f)
        if os.path.isfile(path):
            out.write(f"\n--- {f}\n\n")
            with open(path, encoding="utf-8", errors="replace") as fh:
                out.write(fh.read().rstrip() + "\n")
    if not files:
        out.write("\n(This crate ships no licence file; its licence is the one named above.)\n")
    out.write("\n")
