# Timer, software and external interrupt: masked while mstatus.MIE = 0, taken when enabled,
# cause and priority (external, software, timer), and none lost or repeated in a loop.
# The test device at 0x2000_0010 drives the three lines {external, software, timer}.
    .macro PASS_FAIL            # a0 = 1 pass, else fail code
    li   t0, 0x20000000
    sw   a0, 0(t0)
9:  j    9b
    .endm
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   s0, 0x20000010             # interrupt lines
    li   s1, 0                      # interrupts taken
    li   s3, 0                      # lines as set
    li   s4, 0                      # causes in order, 4 bits each
    li   t0, 0x888
    csrw mie, t0
    # masked: the line is high, mip shows it, nothing is taken
    li   s3, 2
    sw   s3, 0(s0)
    nop
    nop
    nop
    nop
    li   a0, 2
    bnez s1, 1f
    csrr t1, mip
    li   t2, 0x8
    li   a0, 3
    bne  t1, t2, 1f
    # enabled: taken, cause 3
    csrsi mstatus, 8
    nop
    nop
    nop
    nop
    li   a0, 4
    li   t2, 1
    bne  s1, t2, 1f
    li   a0, 5
    li   t2, 0x80000003
    bne  s2, t2, 1f
    csrr t1, mstatus                # MIE is on again after MRET
    andi t1, t1, 8
    li   a0, 6
    beqz t1, 1f
    # all three at once: external, then software, then timer
    li   s4, 0
    li   s3, 7
    sw   s3, 0(s0)
    nop
    nop
    nop
    nop
    nop
    nop
    li   a0, 7
    li   t2, 4
    bne  s1, t2, 1f
    li   a0, 8
    li   t2, 0xB37
    bne  s4, t2, 1f
    # an interrupt in every pass of a loop: the sum and the count must be exact
    li   s1, 0
    li   t3, 0                      # sum
    li   t4, 200                    # counter
2:  li   s3, 1
    sw   s3, 0(s0)                  # timer line
    add  t3, t3, t4
    addi t5, t4, 3
    xor  t6, t5, t3
    lw   t1, 0(sp)
    addi t4, t4, -1
    bnez t4, 2b
    li   a0, 9
    li   t2, 20100
    bne  t3, t2, 1f
    li   a0, 10
    li   t2, 200
    bne  s1, t2, 1f
    li   a0, 1
1:  PASS_FAIL

    .align 4
handler:
    csrr s2, mcause
    andi t0, s2, 15
    slli s4, s4, 4
    or   s4, s4, t0
    li   t1, 3
    li   t2, 2                      # software -> line bit 1
    beq  t0, t1, 3f
    li   t1, 7
    li   t2, 1                      # timer -> bit 0
    beq  t0, t1, 3f
    li   t2, 4                      # external -> bit 2
3:  not  t2, t2
    and  s3, s3, t2
    sw   s3, 0(s0)
    addi s1, s1, 1
    mret
