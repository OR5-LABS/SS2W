# Halting at any moment must neither drop nor repeat an instruction: 200 rounds of an atomic
# increment, multiply, divide, call, trap and misaligned access (tb: halt/resume at random).
    .include "common.inc"
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   a1, 0x80000100
    sw   x0, 0(a1)
    li   a2, 1
    li   s0, 200
    li   s1, 0
    li   s2, 0
    li   s3, 3
    li   s4, 0
    li   s5, 0
    li   s6, 0
1:  amoadd.w x0, a2, (a1)
    mul  t1, s3, s0
    divu t2, t1, s3
    add  s2, s2, t1
    add  s4, s4, t2
    call f
    ecall
    sw   s0, 6(a1)
    lw   t1, 6(a1)
    add  s6, s6, t1
    addi s1, s1, 1
    addi s0, s0, -1
    bnez s0, 1b
    lw   t0, 0(a1)
    li   t1, 200
    li   a0, 2
    bne  t0, t1, 2f                 # 2: atomic increments
    li   a0, 3
    bne  s1, t1, 2f                 # 3: counter
    li   t1, 60300
    li   a0, 4
    bne  s2, t1, 2f                 # 4: products, 3 * (200 + ... + 1)
    li   t1, 20100
    li   a0, 5
    bne  s4, t1, 2f                 # 5: quotients
    li   a0, 6
    bne  s6, t1, 2f                 # 6: misaligned store and load
    li   t1, 400
    li   a0, 7
    bne  s5, t1, 2f                 # 7: one call and one trap per round
    li   a0, 1
2:  PASS_FAIL
f:  addi s5, s5, 1
    ret
    .align 2
handler:
    addi s5, s5, 1
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret
