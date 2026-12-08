"""Differential test against the ukrainian-tn crate.

    python3 tests/crate_diff.py INPUTS.txt [preset ...]

Needs a reference binary that reads lines and prints normalize() for a preset
(env REFCLI, default ../refcli/target/release/refcli: a 15-line Rust program
built against the crate; see README). Runs the Prolog side through
tests/batch_tn.pl and prints every mismatch. With env SCRYER_CLI set to the
built `uk_tn` example (rust/), the Scryer engine is tested instead of SWI."""
import os, subprocess, sys, tempfile

here = os.path.dirname(os.path.abspath(__file__))
refcli = os.environ.get("REFCLI", os.path.join(here, "..", "..", "refcli", "target", "release", "refcli"))
names = {"default": "default", "tts_friendly": "tts", "conservative": "conservative", "search_indexing": "search"}
inputs = open(sys.argv[1], encoding="utf-8").read().split("\n")
inputs = [l for l in inputs if l]
text = "\n".join(inputs) + "\n"
env = {**os.environ, "LANG": "C.UTF-8"}
failed = 0
for preset in (sys.argv[2:] or ["default"]):
    ref = subprocess.run([refcli, names[preset]], input=text, capture_output=True, text=True).stdout.split("\n")
    cmd = ([os.environ["SCRYER_CLI"], preset] if os.environ.get("SCRYER_CLI")
           else ["swipl", os.path.join(here, "batch_tn.pl"), preset])
    pl = subprocess.run(cmd, input=text, capture_output=True, text=True, env=env).stdout.split("\n")
    bad = [(i, r, p) for i, r, p in zip(inputs, ref, pl) if r != p]
    print(f"{preset}: {len(inputs) - len(bad)}/{len(inputs)} identical")
    for i, r, p in bad[:20]:
        print(f"  IN:  {i}\n  REF: {r}\n  PL:  {p}")
    failed += len(bad)
sys.exit(1 if failed else 0)
