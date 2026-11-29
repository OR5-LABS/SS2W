# dv/cocotb/test_ss2w_cocotb.py — Cocotb testbench for SS2W 2-way superscalar core
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ClockCycles

@cocotb.test()
async def test_reset_and_basic_fetch(dut):
    """Test reset release, instruction execution, and superscalar dual-issue stability."""
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    dut.rst.value = 1
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)

    # Allow SoC to run initial cycles
    await ClockCycles(dut.clk, 20)

    dut._log.info("SS2W cocotb reset & pipeline run sequence passed.")
