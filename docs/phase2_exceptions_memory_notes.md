# Member 3 — Exceptions, Cache, TLB, Page-Table Walk (design, verification, results)

Everything below was compiled and run with Verilator (5.020 and 5.032, `-Wall`, no warnings) and
checked against `sw/golden_model.py`. Run `make regress` to reproduce all of it.

## 1. Design

### Exceptions (precise)
| Exception | Detected in | Cause (mcause) |
|---|---|---:|
| Instruction address misaligned (taken JAL/JALR/branch whose target has bit 1 set; `mepc` = the jump's own PC, `rd` not written) | EX | 0 |
| Illegal instruction (bad opcode/funct, bad shift `funct7`) | ID, reported in EX | 2 |
| Load address misaligned | EX | 4 |
| Store address misaligned | EX | 6 |
| ECALL (M-mode) | EX | 11 |
| Load page fault (invalid mapping *or* permission) | MEM (page walker / TLB) | 13 |
| Store page fault (invalid mapping *or* write to read-only page) | MEM | 15 |

* The faulting PC and cause are captured in `mepc_q` / `mcause_q` (internal verification state; there are no CSR
  instructions or `mret`, the project outline does not ask for them).
* Redirect target = `trap_vector` (default `0x100`, `+TRAP_VECTOR=` plusarg / `make TRAP_VECTOR=`).
* Younger instructions (IF/ID, ID/EX and EX/MEM) are turned into bubbles; older instructions already in MEM/WB complete.
  A trap in EX is held while an older load/store is still waiting in MEM (`mem_stall`), so the older instruction always
  finishes first. A MEM-stage fault has priority over anything in EX.
* The faulting instruction never reaches MEM/WB, never writes a register and never writes memory.

### TLB + page-table walk (`rtl/tlb.sv`, `rtl/mem_stage.sv`)
* 4 KiB pages, 20-bit VPN/PPN, **fully associative, FIFO replacement**, valid + read/write permission bits per entry.
* Default **4 entries** (README allows 4–8); `make build-tlb8` builds an 8-entry TLB.
* Single-level page table kept in an RTL PTE array, direct-indexed by VPN with a full VPN tag compare:

| Virtual page | Maps to | Permission |
|---|---|---|
| VPN 0–3 (`0x0000–0x3FFF`) | PPN 0–3 (identity) | read/write |
| VPN 4 (`0x4000–0x4FFF`) | PPN 1 (**alias** of page 1) | **read-only** |
| anything else | – | invalid → page fault |

  The alias page makes *real* translation observable (`0x4010` reads what was written to `0x1010`) and is what makes
  permission violations and TLB replacement testable (5 pages > 4 TLB entries).
* A TLB miss costs one page-walk cycle; a successful walk refills the TLB. A walk that finds an invalid PTE or missing
  permission raises the page fault instead of refilling. A permission fault can also come from a TLB hit.

### Data cache (`rtl/cache.sv`)
* 16 sets × 16-byte lines, **direct-mapped** by default; `make build-2way` gives a 2-way set-associative cache.
* Blocking, write-through, write-allocate; tag + valid bits; a miss fills the whole line (4 beats) from backing memory.
* The cache is physically indexed/tagged (it sits behind the TLB), so aliased virtual pages share cache lines.
* Cache hits/misses and TLB hits/misses/walks are counted; hit rates and CPI are printed at the end of every simulation.

## 2. Assertions and coverage (bonus, Member 3 part)
| Where | Assertions |
|---|---|
| `core_top.sv` | **E1** every exception redirects to `trap_vector` (even with a simultaneous jump/mispredict); trap_ex/trap_mem exclusive · **E2/E7** after a trap IF/ID, ID/EX and EX/MEM hold bubbles · **E3** a MEM wait stalls IF and ID · **E4** only aligned accesses reach MEM · **E5** causes are legal and match the access type · **E6** `mepc/mcause` hold the faulting PC/cause · **E8** the faulting instruction never reaches MEM/WB; no illegal/ECALL instruction retires · **E9** an older instruction in MEM completes when an EX trap is taken · **E10** a misaligned jump/branch target always traps (never silently followed) and the trapping jump issues no redirect of its own |
| `mem_stage.sv` | **M1** only in-range physical addresses reach the cache · **M2** each TLB miss ⇒ exactly one page walk · **M3** refill only during a walk with a permitted PTE · **M4** a store never reaches the cache through a read-only PTE · **M5** fault/ready/cache-request exclusivity · **M6** backing memory is written only for a valid in-flight store · **M7** faults only for invalid/permission-violating accesses · **M8** page offset preserved |
| `cache.sv` | **C1** one hit-or-miss per request · **C2** response only for a live request · **C3** no response on a miss · **C4** fill beats stay in the missing line · **C5** write-through behaviour · **C6** no duplicate tags per set, hit way in range |
| `tlb.sv` | **T1** no duplicate VPNs · **T2** counters move only after a lookup · **T3** permission fault only on a hit · **T4** correct PPN/offset on hit · **T5** FIFO pointer in range |

Coverage counters (printed as `COVERAGE_EX`, `COVERAGE_MEM`, `COVERAGE_MMU`, `COVERAGE_CACHE`, `COVERAGE_TLB`):
exception types, load/store page faults, invalid vs. permission faults (page-walk and TLB-hit), traps with an older
instruction in flight, read/write hits and misses, **cache replacements**, line fills, way-1 hits, **TLB refills and
replacements**, alias-page accesses, cache wait cycles.

### Do the checks actually catch bugs? (deliberate-bug experiments)
Seven bugs were injected one at a time; every one is caught:

| Injected bug | Caught by |
|---|---|
| Permission check removed in the page walk | assertion M4 (`mem_perm_walk.s`) |
| TLB ignores permission bits on a hit | assertion M4 (`mem_perm_tlbhit.s`) |
| Wrong cause code for misaligned load | assertion E5 (`exc_multi.s`) |
| PTE VPN tag compare removed | golden-model trace mismatch (`exc_page_fault_alias_index.s`) |
| TLB FIFO pointer never advances | `# EXPECT tlb_hits` mismatch (`mem_tlb_replace.s`) |
| Faulting MEM instruction still retires | assertion E8 (`exc_page_fault.s`, `mem_perm_tlbhit.s`) |
| 2-way cache returns the wrong way | golden-model trace mismatch (`mem_conflict.s`) |

(The last one was initially *missed* because the test read only zeros; the test now stores distinct values.)

## 3. Tests (`tb/programs/`)
`run_test.py` checks, for every test: the retirement trace, the **exception PC and cause** log, every
`# EXPECT key=value` line against the simulator counters, and that no assertion fired. The EXPECT values below were
worked out by hand before running.

| Test | Purpose | Key expected counters (default build) |
|---|---|---|
| `mem_basic.s` | cold miss, hits, byte/half/word lanes | cache 7 hit / 2 miss, TLB 8 hit / 1 miss |
| `mem_locality.s` | 4 passes over 2 lines | cache 30 hit / 2 miss (93.8 %), TLB 31 / 1 |
| `mem_conflict.s` | same-set thrashing | DM: 0 hit / 8 miss / 7 replacements; **2-way: 6 hit / 2 miss** |
| `mem_alias.s` | translation through the alias page | cache 3 hit / 1 miss, TLB 2 hit / 2 miss |
| `mem_tlb_replace.s` | FIFO replacement | TLB 2 hit / 7 miss / 3 replacements; cache hit on alias only |
| `mem_perm_tlbhit.s` | store to read-only page, TLB hit | 1 perm fault (cause 15), store never reaches cache |
| `mem_perm_walk.s` | store to read-only page, TLB miss | fault during walk; memory proven unmodified |
| `exc_ecall / illegal / load_misaligned / store_misaligned.s` | single exceptions | PC + cause checked |
| `exc_jump_misaligned.s` | 7 misaligned JAL/JALR/branch traps (odd JALR immediate, `rd==rs1`, `rd=x0`, older store in MEM, first-execution mispredict) + 2 legal look-alikes (not-taken misaligned branch, odd-but-aligned JALR) | cause 0 at the jump's PC, `rd` untouched, no wrong-path retirement |
| `exc_page_fault.s`, `exc_store_page_fault.s` | invalid pages, causes 13 / 15 | – |
| `exc_page_fault_alias_index.s` | VPN 8 must not alias PTE 0 | tag-compare check |
| `exc_multi.s` | 9 exceptions in one run (handler resumes the program) incl. older load miss + ECALL | `exceptions=9` |

Random differential testing (`sw/gen_random.py`): random programs with forwarding hazards, forward branches, loads/stores
to all five pages, and occasional misaligned/unmapped/read-only accesses. 360+ programs matched the golden model on the
default, 2-way and 8-entry-TLB builds (about 40 % of them contain traps), all assertions enabled.

## 4. CPI with and without the memory hierarchy
`make cpi` (table in `docs/cpi_results.md`). Ideal baseline = `+define+NO_MEMHIER` (1-cycle memory, no TLB/cache).

| Program | CPI ideal | CPI TLB+cache | Cache hit % | TLB hit % |
|---|---:|---:|---:|---:|
| mem_locality.s | 1.122 | 1.633 | 93.8 | 96.9 |
| mem_basic.s | 1.308 | 3.692 | 77.8 | 88.9 |
| mem_conflict.s | 1.333 | 6.250 | 0.0 | 87.5 |
| mem_tlb_replace.s | 1.235 | 5.059 | 11.1 | 22.2 |

Good locality keeps the slowdown small (1.45×); conflict misses and TLB thrashing cost 4–5×.

## 5. Commands
```bash
make test PROGRAM=tb/programs/mem_basic.s          # one test (default config)
make build-2way && make test PROGRAM=tb/programs/mem_conflict.s BUILD_DIR=obj_2way CONFIG=2way
make regress                                       # everything on 3 configurations + random + CPI
make cpi                                           # CPI table only
make random                                        # 100 random programs
```
Waveforms: every run writes `dump.vcd` (GTKWave / WaveTrace).

## 6. Limitations (state these in the report)
* Only the **data side** goes through the TLB and cache; instruction fetch uses the ideal `imem` (the project outline says
  the I-side is "if needed").
* The page table is a small register array in RTL, not stored in backing RAM, and the walk takes one cycle. PTE format is
  not Sv32.
* Every load/store takes ≥ 3 cycles even on a hit (lookup, cache access, response), which inflates CPI versus a
  single-cycle cache. This is a simplification, not a correctness issue.
* No CSR instructions / `mret`; `mepc`/`mcause` are internal and only visible through the trap log and assertions.
  Handlers in the tests therefore either end in `ebreak` or jump back to a fixed address.
* Page faults cover permission violations too (RISC-V uses causes 13/15 for both).
* Instruction-address-misaligned (cause 0) is implemented for taken JAL, JALR and conditional branches (no C
  extension, so any target with bit 1 set). JALR clears bit 0 *before* the check, so an odd target whose bit 1 is
  clear is legal. A branch that is not taken never traps. The exception is raised at the jump (not at the target
  fetch), so `mepc` is the jump's PC and `rd` is not written; a trapping branch also does not train the BHT/BTB.
  A misaligned `trap_vector` itself is not diagnosed in RTL (the testbench always uses an aligned vector).
