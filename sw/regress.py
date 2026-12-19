#!/usr/bin/env python3
"""
regress.py — one-command regression for the whole project.

For each configuration (default, 2way, tlb8) it rebuilds the simulator, runs every
tb/programs/*.s test through sw/run_test.py (golden-model trace, exception PC/cause
log, EXPECT counters, all RTL assertions) and a batch of random programs.
Finally it builds the ideal-memory baseline and prints the CPI comparison.

    python3 sw/regress.py [--random 60] [--skip-build]
"""

import argparse
import glob
import subprocess
import sys

CONFIGS = [("default", "obj_dir", "build"), ("2way", "obj_2way", "build-2way"),
           ("tlb8", "obj_tlb8", "build-tlb8")]


def sh(cmd, **kw):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **kw)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--random", type=int, default=60, help="random programs per configuration")
    ap.add_argument("--skip-build", action="store_true")
    args = ap.parse_args()

    tests = sorted(glob.glob("tb/programs/*.s"))
    bad = 0
    summary = []
    for cfg, bdir, target in CONFIGS:
        if not args.skip_build:
            if cfg == "default":
                sh(["rm", "-rf", bdir])
            b = sh(["make", target])
            if b.returncode != 0:
                print(b.stdout)
                sys.exit(f"build failed for {cfg}")
        passed, failed = 0, []
        for t in tests:
            r = sh([sys.executable, "sw/run_test.py", t, "--sim", f"{bdir}/Vtb_core", "--config", cfg])
            if r.returncode == 0 and "PASS" in r.stdout:
                passed += 1
            else:
                failed.append(t)
                print(f"--- {cfg}: {t}\n" + "\n".join(r.stdout.splitlines()[-10:]))
        rr = sh([sys.executable, "sw/gen_random.py", "--count", str(args.random), "--seed", "5000",
                 "--sim", f"{bdir}/Vtb_core", "--config", cfg])
        rand_ok = rr.returncode == 0
        if not rand_ok:
            print(rr.stdout)
        summary.append((cfg, passed, len(tests), rand_ok))
        bad += len(failed) + (0 if rand_ok else 1)

    print("\n== Regression summary ==")
    for cfg, p, n, ok in summary:
        print(f"  {cfg:8s} directed {p}/{n}   random {args.random}/{args.random if ok else '?'}"
              f"{'' if ok else '  FAILED'}")
    if not args.skip_build:
        sh(["make", "build-ideal"])
    c = sh([sys.executable, "sw/cpi_compare.py", "--md", "docs/cpi_results.md"])
    print("\n== CPI with vs. without memory hierarchy ==\n" + c.stdout)
    if c.returncode != 0:
        bad += 1
    print("REGRESSION " + ("PASSED" if bad == 0 else "FAILED"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
