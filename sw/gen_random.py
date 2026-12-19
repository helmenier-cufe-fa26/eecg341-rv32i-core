#!/usr/bin/env python3
"""
gen_random.py — random differential tester (RTL vs sw/golden_model.py).

Generates random RV32I programs that stress forwarding, load-use stalls,
branches, the TLB (five pages + one read-only alias), the cache, and
exceptions (misaligned access, unmapped page, store to the read-only page),
then runs every program through sw/run_test.py, which checks the retirement
trace and the (pc, cause) trap log against the golden model.

Usage:
    python3 sw/gen_random.py --count 100 --seed 1 --sim obj_dir/Vtb_core
    python3 sw/gen_random.py --count 1 --seed 7 --emit      # just print a program

Programs are < 64 words; the trap handler sits at 0x100 (addi x10,x0,1 ; ebreak).
Base registers x1..x5 hold one address in each of virtual pages 0..4 and are
never overwritten; x16 holds an address in the unmapped page 5.
"""

import argparse
import os
import random
import subprocess
import sys

BASES = {1: 0x0100, 2: 0x1200, 3: 0x2300, 4: 0x3400, 5: 0x4000}  # VPN 0..3 RW, 4 = RO alias
INVALID_BASE_REG, INVALID_BASE = 16, 0x5000
WORK = list(range(6, 16))          # registers the program may overwrite
R_OPS = ["add", "sub", "and", "or", "xor", "sll", "srl", "sra", "slt", "sltu"]
I_OPS = ["addi", "andi", "ori", "xori", "slti", "sltiu"]
SH_OPS = ["slli", "srli", "srai"]
BR_OPS = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]
LOADS = [("lw", 4), ("lh", 2), ("lhu", 2), ("lb", 1), ("lbu", 1)]
STORES = [("sw", 4), ("sh", 2), ("sb", 1)]


def reg(rng):
    return f"x{rng.choice(WORK)}"


def src(rng):
    return f"x{rng.choice(WORK + [0])}"


def misalign(rng):
    """Occasionally add 2 to a branch/jal offset. If the control transfer is taken the target
    has bit 1 set -> instruction-address-misaligned (cause 0) at the jump's PC; a branch that
    is not taken must not trap at all."""
    return 2 if rng.random() < 0.2 else 0


def gen_instr(rng, remaining):
    """Return one instruction line. `remaining` = instructions left after this one."""
    k = rng.random()
    if k < 0.22:
        return f"{rng.choice(R_OPS)} {reg(rng)}, {src(rng)}, {src(rng)}"
    if k < 0.34:
        return f"{rng.choice(I_OPS)} {reg(rng)}, {src(rng)}, {rng.randint(-2048, 2047)}"
    if k < 0.40:
        return f"{rng.choice(SH_OPS)} {reg(rng)}, {src(rng)}, {rng.randint(0, 31)}"
    if k < 0.44:
        return f"lui {reg(rng)}, {rng.randint(0, 0xFFFFF)}"
    if k < 0.46:
        return f"auipc {reg(rng)}, {rng.randint(0, 0xFFFFF)}"
    if k < 0.66:  # load
        op, size = rng.choice(LOADS)
        base = rng.choice([1, 2, 3, 4, 5, 1, 2])
        off = rng.randrange(0, 200, size)
        if rng.random() < 0.015:
            off += 1 if size > 1 else 0                      # misaligned load
        if rng.random() < 0.015:
            base = INVALID_BASE_REG                          # unmapped page
        return f"{op} {reg(rng)}, {off}(x{base})"
    if k < 0.82:  # store
        op, size = rng.choice(STORES)
        base = rng.choice([1, 2, 3, 4, 1, 2])
        if rng.random() < 0.015:
            base = 5                                         # read-only alias: permission fault
        if rng.random() < 0.01:
            base = INVALID_BASE_REG
        off = rng.randrange(0, 200, size)
        if rng.random() < 0.015 and size > 1:
            off += 1                                         # misaligned store
        return f"{op} {src(rng)}, {off}(x{base})"
    if k < 0.93 and remaining >= 2:  # forward branch skipping 1..3 instructions
        skip = rng.randint(1, min(3, remaining - 1))
        return f"{rng.choice(BR_OPS)} {src(rng)}, {src(rng)}, {4 * (skip + 1) + misalign(rng)}"
    if k < 0.95 and remaining >= 2:
        skip = rng.randint(1, min(2, remaining - 1))
        return f"jal x0, {4 * (skip + 1) + misalign(rng)}"
    if k < 0.955:
        return "ecall"
    return f"addi {reg(rng)}, {src(rng)}, {rng.randint(-8, 8)}"


def gen_program(seed, max_body=40):
    rng = random.Random(seed)
    lines = [f"# random program seed={seed}"]
    for r, addr in BASES.items():
        lines += [f"lui x{r}, {addr >> 12}", f"addi x{r}, x{r}, {addr & 0xFFF}"]
    lines += [f"lui x{INVALID_BASE_REG}, {INVALID_BASE >> 12}"]
    for r in WORK:                       # non-zero seeds for the work registers
        lines.append(f"addi x{r}, x0, {rng.randint(-100, 100)}")
    n = rng.randint(18, max_body)
    for i in range(n):
        lines.append(gen_instr(rng, n - i - 1))
    lines.append("ebreak")
    # jumps/branches that skip over the end land on ebreak or the nop padding
    words = sum(1 for l in lines if not l.startswith("#"))
    assert words < 64, words
    lines += ["nop"] * (64 - words)
    lines += ["handler:", "addi x10, x0, 1", "ebreak"]
    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--count", type=int, default=50)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--sim", default="obj_dir/Vtb_core")
    ap.add_argument("--config", default="default")
    ap.add_argument("--emit", action="store_true", help="print the first program and exit")
    ap.add_argument("--outdir", default="/tmp/rv32i_random")
    args = ap.parse_args()

    if args.emit:
        sys.stdout.write(gen_program(args.seed))
        return

    os.makedirs(args.outdir, exist_ok=True)
    failures = []
    traps = 0
    for i in range(args.count):
        seed = args.seed + i
        path = os.path.join(args.outdir, f"rand_{seed}.s")
        with open(path, "w") as f:
            f.write(gen_program(seed))
        r = subprocess.run([sys.executable, "sw/run_test.py", path, "--sim", args.sim,
                            "--max-cycles", "3000", "--config", args.config],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if "trap(s) checked" in r.stdout:
            traps += 1
        if r.returncode != 0 or "PASS" not in r.stdout:
            failures.append(seed)
            print(f"seed {seed}: FAIL")
            print("\n".join(r.stdout.splitlines()[-12:]))
    print(f"random[{args.config}]: {args.count - len(failures)}/{args.count} programs match the "
          f"golden model ({traps} of them ended in or contained a trap)")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
