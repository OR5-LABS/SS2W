# SS2W - design notes

SS2W starts up to two instructions per cycle, in program order, in a five-stage pipeline. All
memories are clocked: a block RAM or an SRAM macro answers one cycle after the address.

## Pipeline

| Stage | Work |
|---|---|
| F1 | Reads a block of two neighbouring words. The predictor alone decides which block comes next |
| F2 | Cuts up to two instructions of 16 or 32 bits out of the halfword buffer and expands them |
| D | Takes one or two instructions from the queue, decodes, reads the registers, decides where each operand comes from |
| X | Two ALUs; one address adder, one compare unit, one jump adder, one multiplier; CSRs, traps; address phase of the data memory |
| W | Load data and product arrive. The register file is written one cycle later, from registers |

## Pairs

Two neighbouring instructions A (older) and B start together when

- B does not read or write the register that A writes,
- the pair has at most one load or store, one branch or jump, and one multiply, and no load
  together with a multiply,
- B is not a store behind a branch,
- neither is a divide, an atomic, a CSR or system instruction or a fence, and neither is illegal,
- no operand has to be waited for.

16-bit and 32-bit instructions pair freely, at any halfword address. The target of a predicted
jump can be paired with the jump.

## Fetch and prediction

- Per word there is one entry with target, type and tag (2 x 512 entries) and one 2-bit counter
  (2 x 4,096, indexed with 12 bits of history), all in block RAM and read with the same address
  as the instructions.
- An entry belongs to the last halfword of a branch or jump. Everything up to there is fetched
  before the target, so a branch may cross a block boundary.
- Each entry holds its target and, ready to use, the index of the second word to read. No adder
  lies between a prediction and the next memory access.
- A return stack of 8 addresses predicts returns.
- X checks every prediction. A correction leaves from a register and costs four cycles. The pair that
  entered X in the meantime, and B behind a wrong branch in the same pair, are cancelled by that register.
- A stale entry, for example after code was modified, can mark the first half of a 32-bit
  instruction as the end of a branch. F2 notices this and fetches that instruction again without
  prediction.

## Results and waiting

| Result of | Used by the next pair | Waiting |
|---|---|---|
| ALU, LUI, AUIPC, link address | yes | 0 cycles |
| Load, multiply | from the register `late_q` | 1 cycle |
| Divide | the pipeline waits | 3 to 20 cycles, by the size of the quotient |
| Load or store across a word boundary | - | 1 cycle more, two accesses; the whole core stands still |
| CSR, system instruction, atomic | go alone into an empty X | nothing follows for two cycles |

## Traps, interrupts, debug

- Changes of the CSRs leave X through registers and take effect one cycle later. A CSR or system
  instruction and an interrupt enter X only when it is empty, so software sees no difference.
- An interrupt is taken between two instructions, in front of the oldest one that has not started.
- A debug halt stops D; the pipeline runs empty and `dpc` is the next instruction.

## Memory wait

With `MEM_STALL = 1` the whole core stands still while `mem_stall` is high. A memory raises it
in the cycles after an access that it cannot answer at once.

The instruction memory has to keep its output while `imem_en` is low, the data memory until the next read.

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `RESET_PC` | 0 | first instruction |
| `RVC_PAIR` | 1 | 16-bit instructions can be paired |
| `IRQ_EN` | 1 | timer, software and external interrupt; with 0 `mie` reads zero |
| `MEM_STALL` | 0 | use the input `mem_stall` |
| `BTB_BITS`, `BTB_TAG` | 9, 6 | index and tag bits of the target entries |

## Memory map of the simulation SoC

| Address | Use |
|---|---|
| `0x0000_0000` | instruction memory, 32 KB |
| `0x8000_0000` | data memory, 32 KB |
| `0x2000_0000` | `tohost`: result of a test program |
| `0x2000_0010` | interrupt lines {external, software, timer} |

## Files

```
rtl/ss2w_pkg.sv      types shared by fetch and core
rtl/ss2w_fetch.sv    F1, halfword buffer, F2, queue, predictor
rtl/ss2w_core.sv     D, X, W, traps, debug port, RVFI
rtl/ss2w_alu.sv      ALU
rtl/ss2w_div.sv      divider, two quotient bits per cycle
rtl/ss2w_regfile.sv  4 read and 2 write ports from LUT memory
rtl/ss2w_soc.sv      simulation SoC with clocked memories
```
