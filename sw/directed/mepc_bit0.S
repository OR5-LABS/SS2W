# mepc bit 0 is always zero (IALIGN = 16).
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    li   t0, 0x101
    csrw mepc, t0
    csrr t1, mepc
    li   t0, 0x100
    bne  t1, t0, fail
pass:
    li   a0, 1
    j    done
fail:
    li   a0, 2
done:
    li   t6, 0x20000000
    sw   a0, 0(t6)
1:  j    1b
