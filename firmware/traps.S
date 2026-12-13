# traps.S: makes every trap of the core happen once and checks what the
# CSR file saved: mcause, mepc and mtval. Prints "TRAPS OK" on UART0, or
# "FAIL x" with x the test letter (A is test 1) and stops.
#
# Each test puts the address to go on at in s5 and the expected mcause,
# mepc and mtval in s6, s7, s8, then does the thing that traps. The
# handler copies mcause, mepc and mtval to s2, s3, s4, turns interrupts
# off and returns to s5, where check compares.

    .equ UART0,     0x10001000
    .equ MTIMECMP,  0x02004000
    .equ MTIME,     0x0200BFF8
    .equ DATA,      0x00010000
    .equ NOWHERE,   0x20000000      # no device answers here
    .equ CODE_END,  0x00000800      # first address past the 2 KB code SRAM

    .macro TEST n, cause, epc, tval, cont
    li   s1, \n
    li   s6, \cause
    la   s7, \epc
    li   s8, \tval
    la   s5, \cont
    .endm

    .section .text.start
    .globl _start
_start:
    li   sp, 0x00010800
    la   t0, handler
    csrw mtvec, t0

    # A: illegal instruction (all zeros), mtval is the instruction
    TEST 1, 2, t1, 0, c1
t1: .word 0
c1: call check

    # B: ECALL from Machine mode
    TEST 2, 11, t2, 0, c2
t2: ecall
c2: call check

    # C: EBREAK, mtval is its PC
    li   s1, 3
    li   s6, 3
    la   s7, t3
    la   s8, t3
    la   s5, c3
t3: ebreak
c3: call check

    # D: misaligned load
    TEST 4, 4, t4, DATA + 1, c4
    li   t0, DATA + 1
t4: lw   t1, 0(t0)
c4: call check

    # E: load access fault, nothing at that address
    TEST 5, 5, t5, NOWHERE, c5
    li   t0, NOWHERE
t5: lw   t1, 0(t0)
c5: call check

    # F: misaligned store
    TEST 6, 6, t6, DATA + 2, c6
    li   t0, DATA + 2
t6: sw   t1, 0(t0)
c6: call check

    # G: store access fault
    TEST 7, 7, t7, NOWHERE, c7
    li   t0, NOWHERE
t7: sw   t1, 0(t0)
c7: call check

    # H: jump to a target with bit 1 set, mtval is the target
    li   s1, 8
    li   s6, 0
    la   s7, t8
    la   s8, c8
    addi s8, s8, 2
    la   s5, c8
    mv   t0, s8
t8: jalr zero, 0(t0)
c8: call check

    # I: fetch outside the code SRAM, mepc and mtval are that address
    TEST 9, 1, CODE_END, CODE_END, c9
    li   t0, CODE_END
    jalr zero, 0(t0)
c9: call check

    # J: a removed CSR (0x7C0) is illegal, mtval is the instruction
    li   s1, 10
    li   s6, 2
    la   s7, t10
    li   s8, 0x7c0022f3            # csrrs t0, 0x7c0, zero
    la   s5, c10
t10: csrr t0, 0x7c0
c10: call check

    # K: the PMP CSRs are gone too (pmpcfg0, 0x3A0)
    li   s1, 11
    li   s6, 2
    la   s7, t11
    li   s8, 0x3a0022f3            # csrrs t0, pmpcfg0, zero
    la   s5, c11
t11: csrr t0, 0x3a0
c11: call check

    # L: machine timer interrupt, mcause has bit 31 set. The interrupt ends
    # the WFI, so WFI is done and mepc is the instruction after it.
    li   s1, 12
    li   s6, 0x80000007
    la   s7, t12b
    li   s8, 0
    la   s5, c12
    li   t0, MTIME
    lw   t1, 0(t0)
    addi t1, t1, 3                 # a few ticks from now
    li   t0, MTIMECMP
    sw   zero, 4(t0)
    sw   t1, 0(t0)
    li   t0, 0x80                  # MTIE
    csrw mie, t0
    csrsi mstatus, 8               # MIE
t12: wfi
t12b: j    t12
c12: call check

    # M: mstatus reads MPP = 3, Machine mode, the only mode
    li   s1, 13
    csrr t0, mstatus
    srli t0, t0, 11
    andi t0, t0, 3
    li   t1, 3
    bne  t0, t1, fail

    la   a0, ok
    call puts
done:
    j    done

# the trap handler: save, quiet the timer, go on at s5
handler:
    csrr s2, mcause
    csrr s3, mepc
    csrr s4, mtval
    csrw mie, zero
    csrw mepc, s5
    mret

# check: the saved values against s6, s7, s8; a test with no trap fails too
check:
    bne  s2, s6, fail
    bne  s3, s7, fail
    bne  s4, s8, fail
    li   s2, -1                    # so the next test cannot pass on these
    ret

fail:
    la   a0, bad
    call puts
    li   t0, UART0
    addi t1, s1, 64                # A for test 1
1:  lw   t2, 4(t0)
    andi t2, t2, 1
    bnez t2, 1b
    sw   t1, 0(t0)
2:  j    2b

puts:
    li   t0, UART0
1:  lbu  t1, 0(a0)
    beqz t1, 3f
2:  lw   t2, 4(t0)
    andi t2, t2, 1
    bnez t2, 2b
    sw   t1, 0(t0)
    addi a0, a0, 1
    j    1b
3:  ret

    .section .rodata
ok:  .asciz "TRAPS OK\r\n"
bad: .asciz "FAIL "
