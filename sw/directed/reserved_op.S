# Reserved encodings are illegal instructions, whichever of the two lanes they would go to:
# each one is run alone (after a taken jump) and as the second instruction of a pair.
    .include "common.inc"
    .option norvc
    .macro RES word
    .align 3
    j    8f                         # alone: the jump ends the pair before it
    nop
    nop
8:  .word \word
    .align 3
    li   s2, 1                      # aligned pair: s2 and the reserved instruction
    .word \word
    .endm
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   s0, 0
    li   t1, 5
    li   t2, 3
    li   a3, 0x1234
    RES  0xfe7376b3                 # OP, funct3=7 (AND), funct7=0x7f
    RES  0x407316b3                 # OP, funct3=1 (SLL), funct7=0x20
    RES  0x407376b3                 # OP, funct3=7 (AND), funct7=0x20
    RES  0x02331693                 # SLLI, funct7=1
    RES  0x40331693                 # SLLI, funct7=0x20
    RES  0x02335693                 # SRLI, funct7=1
    RES  0x3400c6f3                 # SYSTEM, funct3=4
    RES  0x0000a00f                 # MISC-MEM, funct3=2
    RES  0x000006f3                 # ECALL with rd
    RES  0x00180073                 # EBREAK with rs1
    RES  0x30280073                 # MRET with rs1
    RES  0x105006f3                 # WFI with rd
    li   a0, 2
    li   t0, 24
    bne  s0, t0, 1f                 # every one must trap
    li   a0, 3
    li   t0, 0x1234
    bne  a3, t0, 1f                 # and none may write its rd
    sub  a3, t1, t2                 # SUB, SRA and SRAI still pair and work
    li   a0, 4
    li   t0, 2
    bne  a3, t0, 1f
    li   t1, -16
    li   t2, 2
    .align 3
    nop
    sra  a3, t1, t2
    nop
    srai a4, t1, 2
    li   t0, -4
    bne  a3, t0, 1f
    bne  a4, t0, 1f
    li   a0, 1
1:  PASS_FAIL
    .align 2
handler:
    csrr t0, mcause
    li   a0, 5
    addi t0, t0, -2
    bnez t0, 1b
    addi s0, s0, 1
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret
