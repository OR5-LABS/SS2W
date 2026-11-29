# ============================================================================
# SS2W Top-Level Makefile
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: all sim bench coremark dhrystone test isa arch debug rvfi clean help formal cocotb rand-cosim coverage

all: sim

sim:
	./build.sh sim

bench: coremark dhrystone

coremark:
	cd coremark && ./run_coremark.sh

dhrystone:
	cd dhrystone && ./run_dhrystone.sh

test:
	./run_tests.sh

isa:
	./run_isa.sh

arch:
	./build.sh arch

debug:
	./run_debug.sh

rvfi:
	./run_rvfi.sh

clean:
	./build.sh clean
	rm -rf build/isa build/test-logs
	rm -f coremark/src/*.elf coremark/src/*.bin coremark/src/*.hex coremark/src/*.log
	rm -f dhrystone/src/*.elf dhrystone/src/*.bin dhrystone/src/*.hex dhrystone/src/*.log

help:
	@echo "SS2W Build System"
	@echo "Targets:"
	@echo "  make sim        - Run baseline smoke test in Verilator"
	@echo "  make bench      - Run CoreMark and Dhrystone benchmarks"
	@echo "  make coremark   - Run CoreMark 1.0 bare-metal benchmark"
	@echo "  make dhrystone  - Run Dhrystone 2.1 bare-metal benchmark"
	@echo "  make test       - Run full regression suite (run_tests.sh)"
	@echo "  make isa        - Run official RISC-V ISA tests (rv32ui, rv32um, rv32mi)"
	@echo "  make debug      - Run RISC-V Debug Module verification suite"
	@echo "  make rvfi       - Run RISC-V Formal Interface trace verification"
	@echo "  make clean      - Clean all build and simulation artifacts"

formal:
	chmod +x formal/run_formal.sh && ./formal/run_formal.sh

cocotb:
	mkdir -p sim
	$(MAKE) -C dv/cocotb VLT_VERSION=5.049

rand-cosim:
	python3 dv/riscv_dv/gen_and_cosim.py --seeds 5

coverage:
	./tests/run_coverage.sh

