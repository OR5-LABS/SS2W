#!/usr/bin/env python3
"""Directed branch-heavy benchmark for measuring Chakra's branch predictor.

Hand-assembled RV32IM (reuses the smoke encoders). The workload is a nested
loop that repeatedly calls a leaf function; the inner loop back-edge is a
highly-biased conditional branch (taken ~N-1 of N times), the function call is
a JAL (predictable via BTB) and the function return is a JALR ra (predictable
via RAS). With no predictor every taken back-edge / call / return eats a
1-cycle flush; the predictor should remove almost all of them.

Success: store 1 to tohost. The accumulator is checked to a known value so a
mispredicted-and-not-corrected pipeline would produce the wrong sum and FAIL,
i.e. this is also a correctness check of the redirect path.
"""
from pathlib import Path
import importlib.util, sys

# import the encoder helpers from build_smoke.py
_spec = importlib.util.spec_from_file_location("smoke", Path(__file__).parent / "build_smoke.py")
# build_smoke.py executes and writes smoke.hex on import; that's fine/harmless.
# We only need its functions, so grab them from the module namespace.
_m = importlib.util.module_from_spec(_spec)
sys.modules["smoke"] = _m
_spec.loader.exec_module(_m)
g = _m.__dict__
addi=g['addi']; add=g['add']; sub=g['sub']; li=g['li']; sw=g['sw']
beq=g['beq']; bne=g['bne']; blt=g['blt']; bge=g['bge']
jal=g['jal']; jalr=g['jalr']; nop=g['nop']

TOHOST = 0x20000000

prog = {}
def emit(addr, *ins):
    for x in ins:
        prog[addr] = x; addr += 4
    return addr

# Registers:
#  x1  = ra (link)
#  x5  = outer counter
#  x6  = inner counter
#  x7  = accumulator
#  x8  = OUTER limit, x9 = INNER limit
#  x10 = tmp arg / return val of leaf
#  x2  = TOHOST base
OUTER = 200
INNER = 50

pc = 0
# --- prologue: set up limits & clear accumulator ---
pc = emit(pc, addi(7,0,0))              # acc = 0
pc = emit(pc, *li(8, OUTER))            # outer limit
pc = emit(pc, *li(9, INNER))            # inner limit
pc = emit(pc, addi(5,0,0))              # outer = 0

OUTER_TOP = pc
pc = emit(pc, addi(6,0,0))              # inner = 0

INNER_TOP = pc
# call leaf(inner) -> returns inner+1 in x10; accumulate.
pc = emit(pc, addi(10,6,0))             # a0 = inner
CALL_SITE = pc
pc = emit(pc, jal(1, 0))                # jal ra, LEAF   (patched) -- BTB/call+RAS push
pc = emit(pc, add(7,7,10))              # acc += ret
pc = emit(pc, addi(6,6,1))             # inner++
# inner loop back-edge: highly biased taken (INNER-1 of INNER times)
INNER_BR = pc
pc = emit(pc, blt(6,9,0))               # if inner < INNER goto INNER_TOP (patched)

pc = emit(pc, addi(5,5,1))              # outer++
OUTER_BR = pc
pc = emit(pc, blt(5,8,0))               # if outer < OUTER goto OUTER_TOP (patched)

# --- check accumulator ---
# acc should be OUTER * sum_{i=0}^{INNER-1}(i+1) = OUTER * (INNER*(INNER+1)/2)
EXPECT = OUTER * (INNER*(INNER+1)//2)
pc = emit(pc, *li(11, EXPECT))
pc = emit(pc, sub(12,7,11))
CHECK_BR = pc
pc = emit(pc, bne(12,0,0))              # if acc != EXPECT goto FAIL (patched)

# --- success: store 1 to tohost ---
pc = emit(pc, *li(2, TOHOST), addi(3,0,1), sw(3,2,0))
SPIN = pc
pc = emit(pc, jal(0,0))

# --- FAIL block ---
FAIL = pc
pc = emit(pc, *li(2, TOHOST), addi(3,0,2), sw(3,2,0))
pc = emit(pc, jal(0,0))

# --- LEAF function: return a0+1 via jalr ra (RAS pop) ---
LEAF = pc
pc = emit(pc, addi(10,10,1))            # a0 = a0 + 1
pc = emit(pc, jalr(0,1,0))              # ret (jalr x0, ra, 0)  -- RAS pop

# --- patch control flow ---
prog[CALL_SITE] = jal(1, LEAF - CALL_SITE)
prog[INNER_BR]  = blt(6,9, INNER_TOP - INNER_BR)
prog[OUTER_BR]  = blt(5,8, OUTER_TOP - OUTER_BR)
prog[CHECK_BR]  = bne(12,0, FAIL - CHECK_BR)

# --- emit hex ---
out = Path(__file__).parent / "build"
out.mkdir(exist_ok=True)
n = max(prog) // 4 + 1
lines = [f"{prog.get(a*4, 0x00000013):08x}" for a in range(n)]
(out / "bpbench.hex").write_text("\n".join(lines) + "\n")
print(f"Wrote {out/'bpbench.hex'} — {n} words")
print(f"OUTER={OUTER} INNER={INNER} EXPECT={EXPECT} LEAF=0x{LEAF:03x} FAIL=0x{FAIL:03x}")
