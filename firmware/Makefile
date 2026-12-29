# Build the flash images with the GNU RISC-V toolchain.
#   make          hello_flash.hex (hello world), traps_flash.hex (the trap test)
#                 dma_spi_flash.hex (the DMA on the SPI port and the flash)
#                 uart_hello_flash.hex (sets up UART0 itself, then hello)
#                 and jtag_hello_flash.hex (what the JTAG flashing test writes)
# Set CROSS for another toolchain prefix.
CROSS   ?= riscv64-unknown-elf-
CC       = $(CROSS)gcc -march=rv32i_zicsr -mabi=ilp32
OBJCOPY  = $(CROSS)objcopy
OBJDUMP  = $(CROSS)objdump

all: hello_flash.hex traps_flash.hex dma_spi_flash.hex uart_hello_flash.hex jtag_hello_flash.hex

%.elf: %.S link.ld
	$(CC) -nostdlib -T link.ld -o $@ $<
%.bin: %.elf
	$(OBJCOPY) -O binary $< $@
%_flash.hex: %.bin
	python3 ../tools/mk_flash.py $< $@
%.lst: %.elf
	$(OBJDUMP) -d $< > $@

clean:
	rm -f *.elf *.bin *_flash.hex *.lst
.PHONY: all clean
