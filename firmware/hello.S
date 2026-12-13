# hello.S: the first program. The SPI loader copies it from the flash into
# the code SRAM at 0x0000_0000 and the core starts here, in Machine mode.
# It prints "Hello, world!" on UART0 and then sleeps.
#
# UART0 is at 0x1000_1000: DATA +0x00 (write a byte to send),
# STATUS +0x04 (bit 0: the send FIFO is full). The baud divider keeps its
# reset value, 115200 baud at 200 MHz.

    .equ UART0,      0x10001000
    .equ UART_DATA,  0x00
    .equ UART_STAT,  0x04
    .equ DATA_TOP,   0x00010800      # end of the 2 KB data SRAM

    .section .text.start
    .globl _start
_start:
    li   sp, DATA_TOP                # stack at the top of the data SRAM
    la   t0, trap
    csrw mtvec, t0                   # any trap goes to trap: below

    la   a0, message
    call puts

sleep:
    wfi                              # nothing to wake us: stay here
    j    sleep

# puts: send the zero-ended string at a0 on UART0
puts:
    li   t0, UART0
1:  lbu  t1, 0(a0)
    beqz t1, 3f
2:  lw   t2, UART_STAT(t0)           # wait while the FIFO is full
    andi t2, t2, 1
    bnez t2, 2b
    sw   t1, UART_DATA(t0)
    addi a0, a0, 1
    j    1b
3:  ret

# trap: a program bug (an illegal instruction, a bad address). Say so and stop.
trap:
    la   a0, oops
    call puts
1:  j    1b

    .section .rodata
message:
    .asciz "Hello, world!\r\n"
oops:
    .asciz "trap!\r\n"
