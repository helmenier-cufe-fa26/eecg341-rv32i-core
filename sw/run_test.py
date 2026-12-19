#!/usr/bin/env python3
"""
run_test.py — Cross-platform test runner (WSL/Linux, Windows MSYS2, macOS).

Assembles .s programs automatically if needed, runs the compiled Verilator
simulation binary, runs sw/golden_model.py, and checks:

  1. the retirement trace (retire_log.txt) against golden_log.txt,
  2. the trap log (trap_log.txt: "<faulting pc> <cause>") against
     golden_traps.txt, so every exception's PC *and* cause are verified,
  3. optional "# EXPECT key=value ..." lines inside the .s file against the
     counters printed by the simulator (cache_hits, cache_misses, tlb_hits,
     tlb_misses, page_walks, exceptions, mispredicts, ...).

Usage:
    python3 sw/run_test.py tb/programs/mem_basic.s [--max-cycles 1000]
"""

import argparse
import difflib
import os
import re
import subprocess
import sys

DEFAULT_TRAP_VECTOR = "0x100"   # must match tb_core.sv / Makefile default


def read_lines(path):
    if not os.path.exists(path):
        return []
    with open(path, "r", encoding="utf-8") as f:
        return f.readlines()


def parse_expectations(src_path, config):
    """Collect `# EXPECT k=v ...` annotations from an assembly source file.

    `# EXPECT[2way] k=v` applies only when --config 2way is given; a plain
    `# EXPECT` applies to the default configuration (direct-mapped cache,
    4-entry TLB). Other configurations ignore plain EXPECT lines unless an
    `# EXPECT[<config>]` line exists for them.
    """
    expect, specific = {}, {}
    if not src_path.endswith(".s") or not os.path.exists(src_path):
        return expect
    with open(src_path, "r", encoding="utf-8") as f:
        for line in f:
            m = re.match(r"\s*#\s*EXPECT(?:\[(\w+)\])?\s+(.*)", line)
            if m:
                target = expect if m.group(1) is None else specific.setdefault(m.group(1), {})
                for kv in m.group(2).split():
                    if "=" in kv:
                        k, v = kv.split("=", 1)
                        target[k.strip()] = int(v, 0)
    if config == "default":
        return expect
    return specific.get(config, {})


def parse_sim_counters(text):
    """Pull every key=value integer out of the PERF / MEMORY / COVERAGE lines."""
    prefixes = {"COVERAGE_CACHE": "cache_", "COVERAGE_TLB": "tlb_", "COVERAGE_MMU": "mmu_"}
    counters = {}
    for line in text.splitlines():
        tag = line.split(" ", 1)[0]
        if tag in ("PERF", "MEMORY") or tag.startswith("COVERAGE"):
            for k, v in re.findall(r"(\w+)=(-?\d+)\b", line):
                counters.setdefault(prefixes.get(tag, "") + k, int(v))
    return counters


def main():
    parser = argparse.ArgumentParser(description="Run RV32I RTL vs Golden Model")
    parser.add_argument("program", help="Path to .s or .hex test program")
    parser.add_argument("--sim", default="obj_dir/Vtb_core", help="Path to Verilator binary")
    parser.add_argument("--max-cycles", type=int, default=1000)
    parser.add_argument("--config", default="default",
                        help="Name of the RTL configuration under test (selects EXPECT[<config>] lines)")
    parser.add_argument("--trap-vector", default=DEFAULT_TRAP_VECTOR,
                        help="Trap handler PC used by both RTL and golden model (default 0x100)")
    args = parser.parse_args()

    prog_path = args.program
    if prog_path.endswith(".s"):
        hex_path = prog_path[:-2] + ".hex"
        print(f"== Assembling {prog_path} -> {hex_path} ==")
        subprocess.run([sys.executable, "sw/asm.py", prog_path, "-o", hex_path], check=True)
    else:
        hex_path = prog_path

    sim_bin = args.sim
    if os.name == "nt" and not sim_bin.endswith(".exe") and os.path.exists(sim_bin + ".exe"):
        sim_bin += ".exe"

    if not os.path.exists(sim_bin):
        print(f"ERROR: Simulation binary '{sim_bin}' not found. Run 'make build' first.", file=sys.stderr)
        sys.exit(1)

    for stale in ("retire_log.txt", "trap_log.txt", "golden_log.txt", "golden_traps.txt"):
        if os.path.exists(stale):
            os.remove(stale)

    print(f"== Running RTL simulation on {hex_path} ==")
    sim_cmd = [sim_bin, f"+PROGRAM={hex_path}", f"+MAX_CYCLES={args.max_cycles}",
               f"+TRAP_VECTOR={args.trap_vector}"]
    sim = subprocess.run(sim_cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    sys.stdout.write(sim.stdout)
    if sim.returncode != 0:
        print(f"FAIL: {hex_path} — simulator exited with code {sim.returncode} "
              f"(assertion failure or runtime error).")
        sys.exit(1)

    print(f"== Running golden model on {hex_path} ==")
    gm_cmd = [
        sys.executable, "sw/golden_model.py", hex_path,
        "--max-instrs", str(args.max_cycles),
        "--out", "golden_log.txt", "--trap-out", "golden_traps.txt",
        "--trap-vector", args.trap_vector,
    ]
    subprocess.run(gm_cmd, check=True)

    ok = True
    golden_lines = read_lines("golden_log.txt")
    rtl_lines = read_lines("retire_log.txt")
    diff = list(difflib.unified_diff(golden_lines, rtl_lines,
                                     fromfile="golden_log.txt", tofile="retire_log.txt"))
    if diff:
        ok = False
        print(f"FAIL: {hex_path} — RTL retirement trace does not match golden_model.py!")
        sys.stdout.writelines(diff)

    g_traps = read_lines("golden_traps.txt")
    r_traps = read_lines("trap_log.txt")
    tdiff = list(difflib.unified_diff(g_traps, r_traps,
                                      fromfile="golden_traps.txt", tofile="trap_log.txt"))
    if tdiff:
        ok = False
        print(f"FAIL: {hex_path} — exception PC/cause log does not match golden_model.py!")
        sys.stdout.writelines(tdiff)

    expect = parse_expectations(prog_path, args.config)
    if expect:
        counters = parse_sim_counters(sim.stdout)
        for key, want in expect.items():
            got = counters.get(key)
            if got != want:
                ok = False
                print(f"FAIL: {hex_path} — EXPECT {key}={want} but simulator reported {got}")

    if ok:
        extra = f", {len(r_traps)} trap(s) checked" if r_traps or g_traps else ""
        extra += f", {len(expect)} counter expectation(s) met" if expect else ""
        print(f"PASS: {hex_path} matches golden_model.py ({len(rtl_lines)} retirements{extra}).")
        sys.exit(0)
    sys.exit(1)


if __name__ == "__main__":
    main()
