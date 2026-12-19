#!/usr/bin/env python3
import argparse
import re
import sys
from pathlib import Path

from vcd.gtkw import GTKWSave


def read_vcd_signals(vcd_path):
    """Read hierarchical signal declarations from a VCD header."""
    scopes = []
    signals = []

    with vcd_path.open("r", encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.strip().split()

            if not parts:
                continue

            if parts[0] == "$enddefinitions":
                break

            if parts[0] == "$scope" and len(parts) >= 3:
                scopes.append(parts[2])

            elif parts[0] == "$upscope":
                if scopes:
                    scopes.pop()

            elif parts[0] == "$var" and len(parts) >= 5:
                try:
                    end_index = parts.index("$end")
                except ValueError:
                    continue

                reference = "".join(parts[4:end_index])
                full_name = ".".join(scopes + [reference])

                if full_name not in signals:
                    signals.append(full_name)

    return signals


COMMON = {
    "clk", "rst_n", "mem_stall", "stall_if", "stall_id",
    "bubble_ex", "ifid_valid_q", "idex_valid_q",
    "exmem_valid_q", "memwb_valid_q",
}

MEMORY_CONTROL = {
    "req_valid", "req_we", "req_addr", "req_wdata", "req_size",
    "resp_rdata", "resp_ready", "mem_req_valid", "mem_req_we",
    "mem_req_addr", "mem_req_wdata", "mem_resp_rdata",
    "mem_resp_ready", "lookup_valid", "vaddr", "tlb_hit",
    "paddr", "refill_en", "refill_vpn", "refill_ppn",
}

EXCEPTION_CONTROL = {
    "mepc", "mcause", "trap_pc", "trap_cause",
    "trap_valid", "exception_valid", "exception_cause",
    "exception_pc", "redirect_ex", "redirect_pc_ex",
    "jump_taken_ex", "jump_target_ex", "jump_misaligned",
    "branch_misaligned", "load_misaligned", "store_misaligned",
    "ifid_valid_q", "idex_valid_q", "exmem_valid_q",
    "memwb_valid_q", "memwb_pc_q", "memwb_rd_q",
}

BRANCH_CONTROL = {
    "fetch_pc", "pred_taken", "pred_taken_if",
    "pred_target", "pred_target_if", "btb_hit", "update_en",
    "update_taken", "update_pc", "update_target",
    "branch_taken_ex", "mispredict_ex", "redirect_ex",
    "redirect_pc_ex", "idex_pred_taken_q",
    "idex_pred_target_q", "perf_branches", "perf_taken",
    "perf_mispred",
}


def base_name(path):
    leaf = path.split(".")[-1]
    return re.sub(r"\[[^]]*\]", "", leaf).lower()


def select_signals(signals, profile):
    groups = {}

    for path in signals:
        name = base_name(path)
        lower_path = path.lower()
        selected_group = None

        if profile == "memory":
            if name in {"clk", "rst_n"}:
                selected_group = "Clock and reset"

            elif name in {
                "mem_stall", "stall_if", "stall_id", "bubble_ex",
                "ifid_valid_q", "idex_valid_q",
            }:
                selected_group = "Pipeline control"

            elif "cache" in lower_path and (
                name in MEMORY_CONTROL
                or any(x in name for x in (
                    "hit", "miss", "fill", "state", "valid",
                    "ready", "addr", "counter", "replac",
                ))
            ):
                selected_group = "Cache"

            elif "tlb" in lower_path and (
                name in MEMORY_CONTROL
                or any(x in name for x in (
                    "hit", "miss", "valid", "refill",
                    "vpn", "ppn", "perm",
                ))
            ):
                selected_group = "TLB"

            elif any(x in lower_path for x in ("walk", "page", "mmu", "pte")):
                selected_group = "Page-table walk"

            elif any(x in name for x in (
                "cache_hits", "cache_misses", "tlb_hits",
                "tlb_misses", "page_walks", "cache_wait",
            )):
                selected_group = "Memory counters"

        elif profile == "exceptions":
            if name in {"clk", "rst_n"}:
                selected_group = "Clock and reset"

            elif name in COMMON or name in {
                "redirect_ex", "redirect_pc_ex", "jump_taken_ex",
                "jump_target_ex", "mispredict_ex",
            }:
                selected_group = "Pipeline and redirect"

            elif (
                name in EXCEPTION_CONTROL
                or any(x in name for x in (
                    "trap", "exception", "misalign",
                    "page_fault", "fault", "flush",
                ))
            ):
                selected_group = "Exception handling"

        elif profile == "branch":
            if name in {"clk", "rst_n"}:
                selected_group = "Clock and reset"

            elif name in BRANCH_CONTROL:
                if name.startswith(("perf_", "cov_")):
                    selected_group = "Performance and coverage"
                elif name.startswith(("update_",)):
                    selected_group = "Predictor updates"
                elif name.startswith(("mispredict", "redirect")):
                    selected_group = "Misprediction and redirect"
                elif name.startswith(("branch_", "idex_")):
                    selected_group = "Branch execution"
                else:
                    selected_group = "Prediction and BTB"

            elif "bp_inst" in lower_path and any(
                x in name for x in ("bht", "btb", "tag", "target", "idx")
            ):
                selected_group = "BHT and BTB internals"

        if selected_group:
            groups.setdefault(selected_group, []).append(path)

    return groups


def main():
    parser = argparse.ArgumentParser(
        description="Generate a GTKWave save file using signals found in a VCD."
    )
    parser.add_argument("vcd", type=Path, help="Input VCD waveform")
    parser.add_argument(
        "profile", choices=["memory", "exceptions", "branch"],
        help="Signal configuration to generate",
    )
    parser.add_argument(
        "--output", type=Path,
        help="Output .gtkw file (optional)",
    )
    args = parser.parse_args()

    vcd_path = args.vcd.resolve()

    if not vcd_path.is_file():
        sys.exit(f"VCD file not found: {vcd_path}")

    output = args.output or vcd_path.with_name(
        f"{args.profile}.gtkw"
    )
    output.parent.mkdir(parents=True, exist_ok=True)

    all_signals = read_vcd_signals(vcd_path)
    groups = select_signals(all_signals, args.profile)

    total = sum(len(items) for items in groups.values())

    if total == 0:
        sys.exit(
            "No matching signals were found. "
            "Check the VCD hierarchy and signal names."
        )

    with output.open("w", encoding="utf-8") as f:
        gtkw = GTKWSave(f)
        gtkw.dumpfile(str(vcd_path))
        gtkw.timestart(0)
        gtkw.treeopen("tb_core")
        gtkw.signals_width(240)

        for group_name, paths in groups.items():
            with gtkw.group(group_name):
                for path in sorted(set(paths)):
                    gtkw.trace(path, datafmt="hex")

    print(f"VCD signals found: {len(all_signals)}")
    print(f"Signals selected:  {total}")

    for group_name, paths in groups.items():
        print(f"\n{group_name}: {len(paths)} signals")
        for path in sorted(set(paths)):
            print(f"  {path}")

    print(f"\nGTKWave configuration created: {output}")


if __name__ == "__main__":
    main()
