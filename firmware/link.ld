/* RV_Boot memory: 2 KB code SRAM at 0, 2 KB data SRAM at 0x1_0000.
   The program and its constants live in the code SRAM; the loader copies
   the first 2 KB of the flash there. */
MEMORY
{
    CODE (rx)  : ORIGIN = 0x00000000, LENGTH = 2K
    DATA (rw)  : ORIGIN = 0x00010000, LENGTH = 2K
}
ENTRY(_start)
SECTIONS
{
    .text   : { *(.text.start) *(.text*) } > CODE
    .rodata : { *(.rodata*) } > CODE
    .data   : { *(.data*) *(.sdata*) } > DATA
    .bss    : { *(.bss*) *(.sbss*) *(COMMON) } > DATA
    /DISCARD/ : { *(.riscv.attributes) *(.comment) }
}
