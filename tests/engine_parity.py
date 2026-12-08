"""Engine parity: the same .pl files on SWI-Prolog (tests/batch_*.pl) and on
Scryer Prolog embedded in Rust (rust/examples/uk_tn.rs) must print identical
output for every input line, in every mode.

    (cd rust && cargo build --release --example uk_tn)
    python3 tests/engine_parity.py INPUTS.txt [mode ...]

Modes: default tts_friendly conservative search_indexing itn flag tokens
sentences, or an options spec such as opt:colon=ratio (see batch_opt.pl).
Set SCRYER_CLI to the uk_tn binary if it is not in rust/target/release/examples."""
import os, subprocess, sys, time

here = os.path.dirname(os.path.abspath(__file__))
target = os.environ.get("CARGO_TARGET_DIR", os.path.join(here, "..", "rust", "target"))
scryer = os.environ.get("SCRYER_CLI", os.path.join(target, "release", "examples", "uk_tn"))
lines = [l for l in open(sys.argv[1], encoding="utf-8").read().split("\n") if l]
text = "\n".join(lines) + "\n"
env = {**os.environ, "LANG": "C.UTF-8"}

def swi(mode):
    if mode in ("default", "tts_friendly", "conservative", "search_indexing"):
        return ["swipl", os.path.join(here, "batch_tn.pl"), mode]
    if mode == "itn":
        return ["swipl", os.path.join(here, "batch_itn.pl")]
    if mode == "flag":
        return ["swipl", os.path.join(here, "batch_flag.pl")]
    if mode in ("tokens", "sentences"):
        return ["swipl", os.path.join(here, "batch_rozpodil.pl"), mode]
    return ["swipl", os.path.join(here, "batch_opt.pl"), mode]

def run(cmd):
    t = time.time()
    out = subprocess.run(cmd, input=text, capture_output=True, text=True, env=env).stdout
    return out.split("\n")[:len(lines)], time.time() - t

failed = 0
for mode in sys.argv[2:] or ["default", "itn", "flag", "tokens"]:
    a, ta = run(swi(mode))
    b, tb = run([scryer, mode])
    bad = [(i, x, y) for i, x, y in zip(lines, a, b) if x != y] + \
          [("<missing output>", "", "")] * (len(lines) - min(len(a), len(b)))
    print(f"{mode}: {len(lines) - len(bad)}/{len(lines)} identical   SWI {ta:.1f}s, Scryer {tb:.1f}s")
    for i, x, y in bad[:10]:
        print(f"  IN:     {i}\n  SWI:    {x}\n  SCRYER: {y}")
    failed += len(bad)
sys.exit(1 if failed else 0)
