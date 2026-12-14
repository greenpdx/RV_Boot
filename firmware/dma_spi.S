# dma_spi.S: the DMA on the SPI port and on the flash. Prints "DMA SPI OK"
# on UART0, or "FAIL x" with x the step that went wrong (A is step 1).
#
# The SPI device is expected to keep the bytes of the first transfer and
# send them back inverted in the second (the CReda demo's testbench
# dma_spi.v is such a device). Its chip select is GPIO 0.
#
#   A  channel 0, MEM_SPI: "Hello SPI device" (16 bytes, from the code
#      SRAM) out the SPI port, CRC on; the CRC must be CRC_TX
#   B  channel 1, SPI_MEM: 16 bytes read into the data SRAM, 0xFF sent
#      out for each, CRC on; the CRC must be CRC_RX
#   C  the bytes read are the message inverted
#   D  channel 0, FLASH_RD: 64 bytes of the flash from address 0 into
#      the data SRAM
#   E  they are the first 64 bytes of the code SRAM, which the loader
#      filled from the same flash
#   T  any trap

    .equ GPIO,       0x10000000      # OUT +0x00, SET +0x04, CLEAR +0x08, DIR +0x10
    .equ UART0,      0x10001000      # DATA +0x00, STATUS +0x04 (bit 0: send FIFO full)
    .equ SPI,        0x10003000      # DATA +0x00, STATUS +0x04, CTRL +0x08, DIV +0x0C
    .equ DMA,        0x10004000      # channel 0 at +0x00, channel 1 at +0x20
    .equ SRC,        0x00            # a channel's registers
    .equ DST,        0x04
    .equ LEN,        0x08
    .equ CTRL,       0x0C            # [3:0] mode [4] CRC on [15:8] fill [31] start
    .equ STATUS,     0x10            # [1] DONE [2] ERROR
    .equ CRC,        0x14
    .equ RX,         0x00010000      # data SRAM: the 16 bytes read on SPI
    .equ FROM_FLASH, 0x00010040      # data SRAM: the 64 bytes read from the flash
    .equ DATA_TOP,   0x00010800
    .equ CRC_TX,     0x5D69          # CRC-16/CCITT-FALSE of "Hello SPI device"
    .equ CRC_RX,     0x5D28          # the same of its bytes inverted

    .section .text.start
    .globl _start
_start:
    li   sp, DATA_TOP
    la   t0, trap
    csrw mtvec, t0
    li   s0, GPIO
    li   s1, SPI
    li   s2, DMA

    li   t0, 1
    sw   t0, 0x10(s0)                # GPIO 0 drives: the chip select
    sw   t0, 0x04(s0)                # high, not selected
    sw   t0, 0x0C(s1)                # SPI DIV 1: SCK is the clock / 4
    sw   zero, 0x08(s1)              # mode 0, MSB first

    # A: the message out, channel 0
    li   s3, 1
    li   t0, 1
    sw   t0, 0x08(s0)                # select the device
    li   t0, 0xFFFF
    sw   t0, CRC(s2)
    la   t0, message
    sw   t0, SRC(s2)
    li   t0, 16
    sw   t0, LEN(s2)
    li   t0, 0x80000016              # start, CRC on, mode 6 MEM_SPI
    sw   t0, CTRL(s2)
    mv   a0, s2
    call wait_dma
    li   t0, 1
    sw   t0, 0x04(s0)                # deselect
    lw   t0, CRC(s2)
    li   t1, CRC_TX
    bne  t0, t1, fail

    # B: 16 bytes in, channel 1
    li   s3, 2
    addi s4, s2, 0x20
    li   t0, 1
    sw   t0, 0x08(s0)
    li   t0, 0xFFFF
    sw   t0, CRC(s4)
    li   t0, RX
    sw   t0, DST(s4)
    li   t0, 16
    sw   t0, LEN(s4)
    li   t0, 0x8000FF17              # start, fill 0xFF, CRC on, mode 7 SPI_MEM
    sw   t0, CTRL(s4)
    mv   a0, s4
    call wait_dma
    li   t0, 1
    sw   t0, 0x04(s0)
    lw   t0, CRC(s4)
    li   t1, CRC_RX
    bne  t0, t1, fail

    # C: what came back is the message inverted
    li   s3, 3
    la   t2, message
    li   t3, RX
    li   t4, 16
1:  lbu  t0, 0(t2)
    xori t0, t0, 0xFF
    lbu  t1, 0(t3)
    bne  t0, t1, fail
    addi t2, t2, 1
    addi t3, t3, 1
    addi t4, t4, -1
    bnez t4, 1b

    # D: 64 bytes of the flash, channel 0
    li   s3, 4
    sw   zero, SRC(s2)
    li   t0, FROM_FLASH
    sw   t0, DST(s2)
    li   t0, 64
    sw   t0, LEN(s2)
    li   t0, 0x80000002              # start, mode 2 FLASH_RD
    sw   t0, CTRL(s2)
    mv   a0, s2
    call wait_dma

    # E: the same as the start of the code SRAM
    li   s3, 5
    li   t2, 0
    li   t3, FROM_FLASH
    li   t4, 16
1:  lw   t0, 0(t2)
    lw   t1, 0(t3)
    bne  t0, t1, fail
    addi t2, t2, 4
    addi t3, t3, 4
    addi t4, t4, -1
    bnez t4, 1b

    la   a0, ok
    call puts
done:
    wfi
    j    done

# wait_dma: until the channel at a0 is DONE; ERROR fails. Clears DONE.
wait_dma:
    lw   t0, STATUS(a0)
    andi t1, t0, 4
    bnez t1, fail
    andi t1, t0, 2
    beqz t1, wait_dma
    li   t1, 2
    sw   t1, STATUS(a0)
    ret

trap:
    li   s3, 20                      # prints FAIL T
fail:
    la   a0, bad
    call puts
    li   t0, UART0
    addi t1, s3, 64                  # A for step 1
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
message: .ascii "Hello SPI device"
ok:      .asciz "DMA SPI OK\r\n"
bad:     .asciz "FAIL "
