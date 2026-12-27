# minstret counts both instructions of a pair, and no instruction that traps.
    .include "common.inc"
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    .align 3
    nop
    csrr s0, minstret               # the next instruction starts an aligned pair
    li   t1, 1                      # eight instructions, four pairs
    li   t2, 2
    li   a1, 3
    li   a2, 4
    li   a3, 5
    li   a4, 6
    li   a5, 7
    li   a6, 8
    csrr s1, minstret
    sub  s1, s1, s0
    li   a0, 2
    li   t0, 9                      # the eight and the first csrr itself
    bne  s1, t0, 1f
    csrw minstret, x0
    ecall                           # not counted; the handler retires 5 instructions
    csrr s1, minstret
    li   a0, 3
    li   t0, 5
    bne  s1, t0, 1f
    li   a0, 1
1:  PASS_FAIL
    .align 2
handler:
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    nop
    mret
