// programs/mist_esr_cov.S — coverage closure stimulus for SS2W
.section .text.init, "ax"
.globl _start

.equ CSR_MSTATUS,       0x300
.equ CSR_MISA,          0x301
.equ CSR_MIE,           0x304
.equ CSR_MTVEC,         0x305
.equ CSR_MSCRATCH,      0x340
.equ CSR_MEPC,          0x341
.equ CSR_MCAUSE,        0x342
.equ CSR_MTVAL,         0x343
.equ CSR_MIP,           0x344
.equ CSR_MCYCLE,        0xB00
.equ CSR_MINSTRET,      0xB02
.equ CSR_MHPMCOUNTER3,  0xB03
.equ CSR_MHPMCOUNTER4,  0xB04
.equ CSR_MHPMCOUNTER5,  0xB05
.equ CSR_MHPMCOUNTER6,  0xB06
.equ CSR_MCYCLEH,       0xB80
.equ CSR_MINSTRETH,     0xB82
.equ CSR_MHPMCOUNTER3H, 0xB83
.equ CSR_MHPMCOUNTER4H, 0xB84
.equ CSR_MHPMCOUNTER5H, 0xB85
.equ CSR_MHPMCOUNTER6H, 0xB86
.equ CSR_MHPMEVENT3,    0x323
.equ CSR_MHPMEVENT4,    0x324
.equ CSR_MHPMEVENT5,    0x325
.equ CSR_MHPMEVENT6,    0x326
.equ CSR_MVENDORID,     0xF11
.equ CSR_MARCHID,       0xF12
.equ CSR_MIMPID,        0xF13
.equ CSR_MHARTID,       0xF14

_start:
    li   sp, 0x80008000

    // 1. Trap setup
    la   t0, trap_handler
    csrw mtvec, t0

    // 2. CSR coverage & HPM events
    li   t1, 0x12345678
    csrw mcause, t1
    csrw mtval, t1
    csrw mscratch, t1
    csrw mepc, t1

    csrwi mscratch, 0x1F
    csrsi mscratch, 0x05
    csrci mscratch, 0x02

    li   t1, 0x00001888
    csrw CSR_MSTATUS, t1
    csrr t2, CSR_MSTATUS
    li   t1, 0x00000888
    csrw CSR_MIE, t1
    csrr t2, CSR_MIE
    csrr t2, CSR_MIP
    csrr t2, CSR_MISA
    csrr t2, CSR_MVENDORID
    csrr t2, CSR_MARCHID
    csrr t2, CSR_MIMPID
    csrr t2, CSR_MHARTID
    // PMP and Security CSRs
    li   t1, 0x1F
    csrw 0x3A0, t1      // pmpcfg0
    csrr t2, 0x3A0
    li   t1, 0x80001000
    csrw 0x3B0, t1      // pmpaddr0
    csrr t2, 0x3B0
    li   t1, 0x7
    csrw 0x747, t1      // mseccfg
    csrr t2, 0x747

    // MPRV and privilege transitions
    li   t1, (1 << 17) | (3 << 11)   // MPRV=1, MPP=3
    csrw CSR_MSTATUS, t1
    csrr t2, CSR_MSTATUS

    // Counters & HPMEVENT setup
    li   t1, 10
    csrw CSR_MCYCLE, t1
    csrw CSR_MCYCLEH, zero
    csrw CSR_MINSTRET, t1
    csrw CSR_MINSTRETH, zero

    li   t1, 1    // HPM_EV_CYCLE
    csrw CSR_MHPMEVENT3, t1
    li   t1, 2    // HPM_EV_INSTRET
    csrw CSR_MHPMEVENT4, t1
    li   t1, 3    // HPM_EV_BRANCH
    csrw CSR_MHPMEVENT5, t1
    li   t1, 4    // HPM_EV_BRTAKEN
    csrw CSR_MHPMEVENT6, t1

    csrw CSR_MHPMCOUNTER3, zero
    csrw CSR_MHPMCOUNTER4, zero
    csrw CSR_MHPMCOUNTER5, zero
    csrw CSR_MHPMCOUNTER6, zero
    csrw CSR_MHPMCOUNTER3H, zero
    csrw CSR_MHPMCOUNTER4H, zero
    csrw CSR_MHPMCOUNTER5H, zero
    csrw CSR_MHPMCOUNTER6H, zero

    // Read back counters & events
    csrr t2, CSR_MCYCLE
    csrr t2, CSR_MCYCLEH
    csrr t2, CSR_MINSTRET
    csrr t2, CSR_MINSTRETH
    csrr t2, CSR_MHPMCOUNTER3
    csrr t2, CSR_MHPMCOUNTER4
    csrr t2, CSR_MHPMCOUNTER5
    csrr t2, CSR_MHPMCOUNTER6
    csrr t2, CSR_MHPMCOUNTER3H
    csrr t2, CSR_MHPMCOUNTER4H
    csrr t2, CSR_MHPMCOUNTER5H
    csrr t2, CSR_MHPMCOUNTER6H
    csrr t2, CSR_MHPMEVENT3
    csrr t2, CSR_MHPMEVENT4
    csrr t2, CSR_MHPMEVENT5
    csrr t2, CSR_MHPMEVENT6

    // Set remaining event selectors
    li   t1, 5    // HPM_EV_LOAD
    csrw CSR_MHPMEVENT3, t1
    li   t1, 6    // HPM_EV_STORE
    csrw CSR_MHPMEVENT4, t1

    // 3. Multiplier / Divider full operations
    li   t0, 0x80000000
    li   t1, -1
    div  t2, t0, t1         // overflow
    rem  t2, t0, t1
    div  t2, t0, x0         // div by zero
    divu t2, t0, x0
    rem  t2, t0, x0
    remu t2, t0, x0
    mulh t2, t0, t1
    mulhsu t2, t0, t1
    mulhu t2, t0, t1

    // Normal multi-cycle divisions
    li   a0, 1000
    li   a1, 7
    div  a2, a0, a1
    rem  a3, a0, a1
    divu a4, a0, a1
    remu a5, a0, a1
    li   a0, -1000
    div  a2, a0, a1
    rem  a3, a0, a1

    // 4. DRAM byte/halfword memory transactions
    li   t2, 0x80001000
    li   t3, 0xA5C3F012
    sw   t3, 0(t2)
    sb   t3, 4(t2)
    sh   t3, 6(t2)
    lb   t4, 4(t2)
    lbu  t4, 4(t2)
    lh   t4, 6(t2)
    lhu  t4, 6(t2)

    // 5. AMO operations
    li   t2, 0x80002000
    li   t3, 10
    sw   t3, 0(t2)
    lr.w      t4, (t2)
    sc.w      t5, t3, (t2)
    amoswap.w t4, t3, (t2)
    amoadd.w  t4, t3, (t2)
    amoxor.w  t4, t3, (t2)
    amoand.w  t4, t3, (t2)
    amoor.w   t4, t3, (t2)
    amomin.w  t4, t3, (t2)
    amomax.w  t4, t3, (t2)
    amominu.w t4, t3, (t2)
    amomaxu.w t4, t3, (t2)

    // 6. Dual-issue superscalar instruction pairs
    li   t0, 1
    li   t1, 2
    add  t2, t0, t1
    sub  t3, t1, t0
    sll  t4, t0, t1
    srl  t5, t1, t0
    and  t6, t0, t1
    or   a0, t0, t1
    xor  a1, t0, t1

    // 7. Traps (ecall, ebreak)
    ecall
    .word 0x00100073

    // 8. Success: write 1 to tohost (0x20000000)
pass:
    li   t0, 0x20000000
    li   t1, 1
    sw   t1, 0(t0)

loop:
    wfi
    j loop

trap_handler:
    csrr t6, mepc
    addi t6, t6, 4
    csrw mepc, t6
    mret
