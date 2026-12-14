# uart_hello.S: a first program the way a real one starts. The SPI loader
# copies it from the flash into the code SRAM at 0x0000_0000 and the core
# starts here, in Machine mode. It sets up UART0 itself, sends
# "Hello, world!" and sleeps. No stack and no calls: every step is in line,
# so each one can be followed in the fetch stage.
#
# UART0 at 0x1000_1000 (rtl/RV_UART.v):
#   +0x00 DATA    write a byte to send
#   +0x04 STATUS  bit 0 send FIFO full, bit 2 all sent (FIFO and shifter
#                 idle); write 1s to bits 5 and 6 to clear the RX errors
#   +0x08 CTRL    bit 0..2 interrupts, 3 flow control, 4 loopback
#   +0x0C BAUD    one bit lasts BAUD + 1 clocks: BAUD = clock / baud - 1
#
# BAUD_DIV is for the CReda demo board: 16 clocks a bit, what its UART
# decoder reads. A chip at 40 MHz sending 115200 baud would use 346.

    .equ UART0,       0x10001000
    .equ UART_DATA,   0x00
    .equ UART_STATUS, 0x04
    .equ UART_CTRL,   0x08
    .equ UART_BAUD,   0x0C
    .equ BAUD_DIV,    15
    .equ TX_FULL,     1              # STATUS bit 0
    .equ TX_DONE,     4              # STATUS bit 2

    .section .text.start
    .globl _start
_start:
    la   t0, halt
    csrw mtvec, t0                   # a trap (a program bug) stops at halt

    # set up UART0
    li   a0, UART0                   # a0 stays the UART base
    sw   zero, UART_CTRL(a0)         # no interrupts, no flow control, no loopback
    li   t0, BAUD_DIV
    sw   t0, UART_BAUD(a0)           # the bit time
    li   t0, 0x60
    sw   t0, UART_STATUS(a0)         # clear any old receive errors

    # send the message, one byte at a time
    la   a1, message
next:
    lbu  t1, 0(a1)                   # the next byte
    beqz t1, sent                    # 0 ends the message
wait:
    lw   t2, UART_STATUS(a0)
    andi t2, t2, TX_FULL
    bnez t2, wait                    # the send FIFO is full: wait
    sw   t1, UART_DATA(a0)           # send it
    addi a1, a1, 1
    j    next

sent:
    lw   t2, UART_STATUS(a0)
    andi t2, t2, TX_DONE
    beqz t2, sent                    # until the last bit is out of the pin
sleep:
    wfi                              # nothing to wake us: stay here
    j    sleep

halt:
    j    halt

    .section .rodata
message:
    .asciz "Hello, world!\r\n"
