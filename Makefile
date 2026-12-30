# APB4 peripheral + UVM testbench (Verilator + Accellera UVM 2020.3.1)
#
#   make setup                    fetch pinned UVM into third_party/
#   make probe                    toolchain capability probe (UVM, randomize, SVA, covergroup)
#   make lint                     Verilator -Wall lint of the RTL
#   make smoke                    one directed UVM test
#   make run TEST=apb_irq_test SEED=7 [WAVES=1] [VERBOSITY=UVM_HIGH]
#   make regress [SEEDS="1 2 .."] directed tests + seeded random regression
#   make coverage                 merged functional + RTL code coverage report
#   make mutations                negative controls (must fail for the right check)
#   make evidence                 refresh docs/evidence/ + docs/img/ waveforms
#   make all                      lint smoke regress coverage mutations
#
# Every target exits nonzero on failure.

SHELL      := /bin/bash
VERILATOR  ?= verilator
PYTHON     ?= python3
UVM_HOME   ?= third_party/uvm-core/src
BUILD      ?= build
SIM_DIR    ?= $(BUILD)/sim
RTL_DUT    ?= rtl/apb4_regs.sv
JOBS       ?= $(shell sysctl -n hw.ncpu 2>/dev/null || nproc)

TEST       ?= apb_smoke_test
SEED       ?= 1
VERBOSITY  ?= UVM_LOW
WAVES      ?= 0
SEEDS      ?= 1 2 3 4 5 6 7 8 9 10
NUM_TXNS   ?= 200

RTL_SRCS := rtl/apb4_regs_pkg.sv $(RTL_DUT)
TB_SRCS  := tb/apb_if.sv tb/apb4_sva.sv tb/apb_agent_pkg.sv tb/apb_env_pkg.sv \
            tb/apb_test_pkg.sv tb/tb_top.sv
UVM_SRCS := $(UVM_HOME)/uvm_pkg.sv scripts/compat/uvm_dpi_verilator.cc

# UVM_HDL_NO_DPI: no HDL backdoor (unused); see scripts/compat/uvm_dpi_verilator.cc.
# -Wno-*: suppress warnings raised inside the third-party UVM sources; RTL is
# linted separately with -Wall (make lint).
VFLAGS := --binary --timing --vpi --timescale 1ns/1ps -j $(JOBS) \
          --assert --coverage-user --coverage-line --coverage-toggle \
          scripts/coverage.vlt \
          -Wno-fatal -Wno-lint -Wno-style -Wno-CONSTRAINTIGN -Wno-SYMRSVDWORD \
          +define+UVM_HDL_NO_DPI +define+UVM_NO_RELNOTES \
          +incdir+$(UVM_HOME) +incdir+$(UVM_HOME)/dpi \
          -CFLAGS "-I$(CURDIR)/scripts/compat -I$(CURDIR)/$(UVM_HOME)/dpi -O1" \
          --top-module tb_top

ifeq ($(WAVES),1)
  SIM_DIR := $(BUILD)/sim_waves
  VFLAGS  += --trace-vcd +define+APB_WAVES
endif

SIM := $(SIM_DIR)/simv

.PHONY: all probe setup lint build smoke run regress coverage mutations evidence clean distclean

all: lint smoke regress coverage mutations

setup: $(UVM_HOME)/uvm_pkg.sv

$(UVM_HOME)/uvm_pkg.sv:
	scripts/setup_uvm.sh

PROBE_DIR := $(BUILD)/probe
probe: $(UVM_HOME)/uvm_pkg.sv
	@mkdir -p $(PROBE_DIR)
	$(VERILATOR) --binary --timing --vpi --coverage-user -j $(JOBS) --Mdir $(PROBE_DIR) -o probe \
	  -Wno-fatal -Wno-lint -Wno-style +define+UVM_HDL_NO_DPI +incdir+$(UVM_HOME) \
	  -CFLAGS "-I$(CURDIR)/scripts/compat -I$(CURDIR)/$(UVM_HOME)/dpi" \
	  $(UVM_HOME)/uvm_pkg.sv scripts/compat/uvm_dpi_verilator.cc scripts/probe/probe.sv \
	  --top-module probe_top > $(PROBE_DIR)/build.log 2>&1 || { tail -30 $(PROBE_DIR)/build.log; exit 1; }
	cd $(PROBE_DIR) && ./probe +UVM_TESTNAME=test +verilator+coverage+file+cov.dat > pass.log 2>&1; \
	  grep -E "\[DRV\]|\[COV\]|SVA pass|UVM_ERROR :|UVM_FATAL :" pass.log; \
	  grep -q "UVM_ERROR :    0" pass.log && grep -q "UVM_FATAL :    0" pass.log && grep -q "items=5" pass.log
	@tr '\001\002' '|=' < $(PROBE_DIR)/cov.dat | grep -E "t=(covergroup|user)" | sed -E "s/.*h=([^']*)' ([0-9]+)/  coverage \1 = \2/"
	cd $(PROBE_DIR) && if ./probe +UVM_TESTNAME=test +FAIL_SVA > fail.log 2>&1; then \
	  echo "PROBE FAIL: deliberate SVA failure did not fail the run"; exit 1; fi; grep "Assertion failed" fail.log
	$(VERILATOR) --binary --timing -Wno-fatal -Wno-lint --Mdir $(PROBE_DIR)/cb -o cbp \
	  scripts/probe/cb_probe.sv --top-module top > $(PROBE_DIR)/cb_build.log 2>&1
	$(PROBE_DIR)/cb/cbp | grep CB_PROBE | tee $(PROBE_DIR)/cb.log; grep -q "errs=0" $(PROBE_DIR)/cb.log
	@echo "PROBE PASS"

lint:
	$(VERILATOR) --lint-only -Wall $(RTL_SRCS) --top-module apb4_regs
	@echo "LINT PASS (rtl, verilator -Wall)"

build: $(SIM)

$(SIM): $(RTL_SRCS) $(TB_SRCS) $(UVM_HOME)/uvm_pkg.sv scripts/coverage.vlt
	@mkdir -p $(SIM_DIR)
	$(VERILATOR) $(VFLAGS) --Mdir $(SIM_DIR) -o simv $(UVM_SRCS) $(RTL_SRCS) $(TB_SRCS) \
	  > $(SIM_DIR)/build.log 2>&1 || { tail -40 $(SIM_DIR)/build.log; exit 1; }
	@echo "built $(SIM) (log: $(SIM_DIR)/build.log)"

# One test, one seed. Log + coverage land in $(BUILD)/runs/<test>_s<seed>/.
run: $(SIM)
	$(PYTHON) scripts/run_test.py --sim $(SIM) --test $(TEST) --seed $(SEED) \
	  --verbosity $(VERBOSITY) --out $(BUILD)/runs --num-txns $(NUM_TXNS) \
	  $(if $(filter 1,$(WAVES)),--waves)

smoke: $(SIM)
	$(PYTHON) scripts/run_test.py --sim $(SIM) --test apb_smoke_test --seed 1 --out $(BUILD)/runs

regress: $(SIM)
	$(PYTHON) scripts/regress.py --sim $(SIM) --out $(BUILD)/regress --seeds $(SEEDS) --num-txns $(NUM_TXNS)

coverage:
	$(PYTHON) scripts/cov_report.py --regress $(BUILD)/regress --out $(BUILD)/coverage

mutations: $(UVM_HOME)/uvm_pkg.sv
	$(PYTHON) scripts/mutations.py --build $(BUILD) --make "$(MAKE)"

# Small, committed evidence: summaries + the collision waveform (clean vs mutant).
WAVE_SIGS := $(foreach s,PCLK PSEL PENABLE PWRITE PADDR PWDATA PREADY event_i pending_q irq_en_q irq_o,--sig tb_top.dut.$(s))
evidence:
	$(MAKE) -s run TEST=apb_irq_test SEED=1 WAVES=1
	$(PYTHON) scripts/mutations.py --build $(BUILD) --make "$(MAKE)" --waves --only w1c_priority
	@mkdir -p docs/img docs/evidence
	$(PYTHON) scripts/wave_svg.py $(BUILD)/runs/apb_irq_test_s1/waves.vcd docs/img/collision_clean.svg \
	  --from 530 --to 610 $(WAVE_SIGS) --mark "575:completion edge: W1C + event" \
	  --title "Clean RTL: event and W1C on the same edge -> pending stays 1, irq_o stays high"
	$(PYTHON) scripts/wave_svg.py $(BUILD)/mut_w1c_priority/runs_sb/apb_irq_test_s1/waves.vcd \
	  docs/img/collision_w1c_priority_mutant.svg --from 530 --to 610 $(WAVE_SIGS) \
	  --mark "575:completion edge: W1C + event" --mark "585:SB_IRQ exp 1 obs 0" \
	  --title "Mutant w1c_priority: W1C wins -> pending and irq_o drop (caught by SB_IRQ and SVA)"
	cp $(BUILD)/regress/summary.md docs/evidence/regression_summary.md
	cp $(BUILD)/coverage/coverage_report.md docs/evidence/coverage_report.md
	cp $(BUILD)/coverage/coverage.json docs/evidence/coverage.json
	cp $(BUILD)/mutations.json docs/evidence/mutations.json
	{ echo "# make mutations: w1c_priority, scoreboard-only run (+no_sva). First diagnostics + summary."; \
	  head -1 $(BUILD)/mut_w1c_priority/runs_sb/apb_irq_test_s1/sim.log; \
	  grep -E "UVM_ERROR" $(BUILD)/mut_w1c_priority/runs_sb/apb_irq_test_s1/sim.log | head -7; \
	  grep -E "SB_SUMMARY" $(BUILD)/mut_w1c_priority/runs_sb/apb_irq_test_s1/sim.log; \
	  echo "# same mutant, SVA enabled:"; \
	  grep -m1 "Assertion failed" $(BUILD)/mut_w1c_priority/runs_sva/apb_irq_test_s1/sim.log; \
	} > docs/evidence/w1c_priority_trace.txt

clean:
	rm -rf $(BUILD)

distclean: clean
	rm -rf third_party
