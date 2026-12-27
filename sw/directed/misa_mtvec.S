# misa reports RV32IMAC; mtvec has direct mode only, so its two low bits read 0.
    .include "common.inc"
    .section .text.init, "ax"
    .globl _start
_start:
    csrr t1, misa
    li   t0, 0x40001105             # MXL=1, I M C A
    li   a0, 2
    bne  t1, t0, 1f
    li   t0, 0x103
    csrw mtvec, t0
    csrr t1, mtvec
    li   t0, 0x100
    li   a0, 3
    bne  t1, t0, 1f
    li   a0, 1
1:  PASS_FAIL
