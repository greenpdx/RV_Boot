# jtag_hello.S: the image tb/RV_JTAG_FLASH_tb.v and tools/jtag_flash.py
# write into the SPI flash over JTAG. The same shape as uart_hello.S —
# set up UART0, print, sleep — with a message that proves the new image
# runs: "Flashed over JTAG!". See uart_hello.S for the UART0 registers.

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
    .asciz "Flashed over JTAG!\r\n"
