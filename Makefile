# ============================================================
# Makefile — RV32I Pipelined Core (Verilator 5+)
# ============================================================
VERILATOR  = verilator
PYTHON     ?= python3
TOP_MODULE ?= tb_core
BUILD_DIR  ?= obj_dir
SIM_BIN    = $(BUILD_DIR)/V$(TOP_MODULE)

PROGRAM    ?= tb/programs/sample_hazards.s
MAX_CYCLES ?= 1000
CONFIG     ?= default
TRAP_VECTOR ?= 0x100

# List rv32i_pkg.sv first so all modules see shared types
RTL_SRCS = rtl/rv32i_pkg.sv \
           rtl/regfile.sv \
           rtl/alu.sv \
           rtl/imem.sv \
           rtl/dmem.sv \
           rtl/if_stage.sv \
           rtl/id_stage.sv \
           rtl/ex_stage.sv \
           rtl/mem_stage.sv \
           rtl/wb_stage.sv \
           rtl/hazard_unit.sv \
           rtl/branch_predictor.sv \
           rtl/cache.sv \
           rtl/tlb.sv \
           rtl/core_top.sv

TB_SRCS  = tb/tb_core.sv

# Verilator 5 flags
VFLAGS = $(EXTRA_VFLAGS) --binary --timing --trace --assert -Wall \
         --timescale 1ns/1ps \
         -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-SYNCASYNCNET \
         --top-module $(TOP_MODULE) \
         --Mdir $(BUILD_DIR)

.PHONY: all build test assemble clean build-2way build-tlb8 build-ideal regress cpi random

all: test

build: $(SIM_BIN)

$(SIM_BIN): $(RTL_SRCS) $(TB_SRCS)
	$(VERILATOR) $(VFLAGS) $(RTL_SRCS) $(TB_SRCS)

test: build
	$(PYTHON) sw/run_test.py $(PROGRAM) --sim $(SIM_BIN) --max-cycles $(MAX_CYCLES) --trap-vector $(TRAP_VECTOR) --config $(CONFIG)

assemble:
	$(PYTHON) sw/asm.py $(PROGRAM)

# ---- Alternative memory-hierarchy configurations (each in its own build dir) ----
#   2way  : 2-way set-associative cache      (+define+CACHE_ASSOC=2)
#   tlb8  : 8-entry TLB                      (+define+TLB_ENTRIES=8)
#   ideal : no TLB / no cache, 1-cycle memory (+define+NO_MEMHIER) - CPI baseline
# EXTRA_VFLAGS is not part of make's dependency tracking, so these always rebuild.
build-2way:
	rm -rf obj_2way && $(MAKE) build BUILD_DIR=obj_2way EXTRA_VFLAGS="+define+CACHE_ASSOC=2"
build-tlb8:
	rm -rf obj_tlb8 && $(MAKE) build BUILD_DIR=obj_tlb8 EXTRA_VFLAGS="+define+TLB_ENTRIES=8"
build-ideal:
	rm -rf obj_ideal && $(MAKE) build BUILD_DIR=obj_ideal EXTRA_VFLAGS="+define+NO_MEMHIER"

# Full regression: every test on default/2way/tlb8, random differential tests, CPI table.
regress:
	$(PYTHON) sw/regress.py

# CPI with vs. without the memory hierarchy -> docs/cpi_results.md
cpi: build build-ideal
	$(PYTHON) sw/cpi_compare.py --md docs/cpi_results.md

# Random differential testing against the golden model (default build)
random: build
	$(PYTHON) sw/gen_random.py --count 100 --sim $(SIM_BIN)

clean:
	rm -rf obj_dir obj_* *.vcd retire_log.txt golden_log.txt trap_log.txt golden_traps.txt
