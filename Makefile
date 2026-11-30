# ============================================================================
# SS2W Top-Level Makefile
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: all sim test debug rvfi clean help

all: sim

sim:
	./build.sh sim

test:
	./run_tests.sh

debug:
	./run_debug.sh

rvfi:
	./run_rvfi.sh

clean:
	./build.sh clean
	rm -rf build/test-logs

help:
	@echo "SS2W Build System"
	@echo "Targets:"
	@echo "  make sim        - Run baseline smoke test in Verilator"
	@echo "  make test       - Run full regression suite (run_tests.sh)"
	@echo "  make debug      - Run RISC-V Debug Module verification suite"
	@echo "  make rvfi       - Run RISC-V Formal Interface trace verification"
	@echo "  make clean      - Clean all build and simulation artifacts"
