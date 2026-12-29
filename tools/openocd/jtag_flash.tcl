# jtag_flash.tcl: write a program into RV_Boot's SPI flash over JTAG,
# with no code on the chip taking part. The debugger halts the core,
# stages the image in the data SRAM over the system bus, and drives the
# DMA's ERASE and FLASH_PG modes; the DMA's CRC-16 hardware checks both
# what was programmed and a full read-back. tb/RV_JTAG_FLASH_tb.v runs
# the same sequence against the RTL; keep the two in step.
#
#   source this after tools/openocd/rv_boot.cfg, then
#     rvb_flash <image.hex>        program the flash and verify it
#     rvb_flash <image.hex> run    ... then copy the first 2 KB into the
#                                  code SRAM and ndmreset: the new image
#                                  runs now, no reset pin needed
#
# The image is a mk_flash.py / mk_boot_flash.py .hex: one byte per line,
# flash address 0 first. Without "run" the chip is left halted; release
# it with the reset pin (which re-runs the boot loader) or "reset run".
#
# Why the resume dance: while the core is halted the debugger owns the
# bus (RV_BUS_ARB), so a DMA transfer that touches memory would starve.
# rvb_flash parks the core on a spin stub (a jal-to-self at the top of
# the code SRAM, dpc pointed at it) and resumes it while each transfer
# runs, halting again to poll STATUS. ERASE never touches the bus, but
# one wait procedure for everything is simpler.

set RVB_CODE     0x00000000   ;# code SRAM, 2 KB: what the loader fills
set RVB_DATA     0x00010000   ;# data SRAM, 2 KB: the staging area
set RVB_STUB     0x000007FC   ;# the spin stub, top of the code SRAM
set RVB_CHUNK    2048
set RVB_SECTOR   4096
set RVB_DMA_SRC  0x10004000
set RVB_DMA_DST  0x10004004
set RVB_DMA_LEN  0x10004008
set RVB_DMA_CTRL 0x1000400C
set RVB_DMA_STAT 0x10004010
set RVB_DMA_CRC  0x10004014
set RVB_ERASE    0x80000005   ;# start | mode 5, LEN in 4 KB sectors
set RVB_FLASH_PG 0x80000014   ;# start | CRC | mode 4
set RVB_FLASH_RD 0x80000012   ;# start | CRC | mode 2

# CRC-16/CCITT-FALSE over a byte list, as the DMA computes it
proc rvb_crc16 {crc bytes} {
    foreach b $bytes {
        set crc [expr {$crc ^ ($b << 8)}]
        for {set i 0} {$i < 8} {incr i} {
            if {$crc & 0x8000} {
                set crc [expr {(($crc << 1) ^ 0x1021) & 0xFFFF}]
            } else {
                set crc [expr {($crc << 1) & 0xFFFF}]
            }
        }
    }
    return $crc
}

# the .hex image as a byte list
proc rvb_read_hex {path} {
    set f [open $path r]
    set bytes {}
    while {[gets $f line] >= 0} {
        set line [string trim $line]
        if {$line eq ""} continue
        lappend bytes [expr "0x$line"]
    }
    close $f
    return $bytes
}

# bytes (padded with 0xFF to words) as a little endian word list
proc rvb_words {bytes} {
    set words {}
    set n [llength $bytes]
    for {set i 0} {$i < $n} {incr i 4} {
        set w 0
        for {set k 3} {$k >= 0} {incr k -1} {
            set j [expr {$i + $k}]
            set b [expr {$j < $n ? [lindex $bytes $j] : 0xFF}]
            set w [expr {($w << 8) | $b}]
        }
        lappend words $w
    }
    return $words
}

# let the started DMA transfer run (the parked core resumed so the DMA
# gets the bus), poll STATUS over halt windows, end halted with DONE
# checked and cleared
proc rvb_dma_wait {what} {
    global RVB_DMA_STAT
    for {set i 0} {$i < 500} {incr i} {
        resume
        sleep 10
        halt
        set st [expr {[lindex [read_memory $RVB_DMA_STAT 32 1] 0]}]
        if {($st & 1) == 0} {
            if {($st & 2) == 0 || ($st & 4) != 0} {
                error "$what: DMA status [format 0x%08x $st]"
            }
            write_memory $RVB_DMA_STAT 32 6
            return
        }
    }
    error "$what: DMA still busy"
}

proc rvb_flash {path {mode ""}} {
    global RVB_CODE RVB_DATA RVB_STUB RVB_CHUNK RVB_SECTOR
    global RVB_DMA_SRC RVB_DMA_DST RVB_DMA_LEN RVB_DMA_CTRL RVB_DMA_CRC
    global RVB_ERASE RVB_FLASH_PG RVB_FLASH_RD

    set img [rvb_read_hex $path]
    set len [llength $img]
    if {$len == 0} { error "$path is empty" }
    set crc [rvb_crc16 0xFFFF $img]
    set sectors [expr {($len + $RVB_SECTOR - 1) / $RVB_SECTOR}]
    echo "$path: $len bytes, CRC-16 [format 0x%04x $crc], $sectors sector(s)"

    # halt (the debugger's halt wakes a core sleeping in WFI) and park it
    halt
    write_memory $RVB_STUB 32 0x0000006F      ;# jal x0, 0
    set_reg [dict create dpc $RVB_STUB]

    # erase, then stage and program chunk by chunk
    write_memory $RVB_DMA_DST 32 0
    write_memory $RVB_DMA_LEN 32 $sectors
    write_memory $RVB_DMA_CTRL 32 $RVB_ERASE
    rvb_dma_wait "ERASE"

    write_memory $RVB_DMA_CRC 32 0xFFFF       ;# one CRC across the chunks
    for {set off 0} {$off < $len} {incr off $RVB_CHUNK} {
        set n [expr {$len - $off < $RVB_CHUNK ? $len - $off : $RVB_CHUNK}]
        set chunk [lrange $img $off [expr {$off + $n - 1}]]
        write_memory $RVB_DATA 32 [rvb_words $chunk]
        write_memory $RVB_DMA_SRC 32 $RVB_DATA
        write_memory $RVB_DMA_DST 32 $off
        write_memory $RVB_DMA_LEN 32 $n
        write_memory $RVB_DMA_CTRL 32 $RVB_FLASH_PG
        rvb_dma_wait "FLASH_PG @$off"
    }
    set got [expr {[lindex [read_memory $RVB_DMA_CRC 32 1] 0] & 0xFFFF}]
    if {$got != $crc} { error "programmed CRC [format 0x%04x $got], want [format 0x%04x $crc]" }

    # verify: read every byte back through the flash pins, one CRC again.
    # FLASH_RD wants a word multiple, so the read runs to the image's
    # word-padded end; the pad bytes are erased flash, 0xFF.
    set wlen [expr {($len + 3) & ~3}]
    set wimg $img
    for {set i $len} {$i < $wlen} {incr i} { lappend wimg 0xFF }
    set wcrc [rvb_crc16 0xFFFF $wimg]
    write_memory $RVB_DMA_CRC 32 0xFFFF
    for {set off 0} {$off < $wlen} {incr off $RVB_CHUNK} {
        set n [expr {$wlen - $off < $RVB_CHUNK ? $wlen - $off : $RVB_CHUNK}]
        write_memory $RVB_DMA_SRC 32 $off
        write_memory $RVB_DMA_DST 32 $RVB_DATA
        write_memory $RVB_DMA_LEN 32 $n
        write_memory $RVB_DMA_CTRL 32 $RVB_FLASH_RD
        rvb_dma_wait "FLASH_RD @$off"
    }
    set got [expr {[lindex [read_memory $RVB_DMA_CRC 32 1] 0] & 0xFFFF}]
    if {$got != $wcrc} { error "read-back CRC [format 0x%04x $got], want [format 0x%04x $wcrc]" }

    if {$mode eq "run"} {
        # the loader only re-runs from the reset pin; to run the new image
        # now, put its first 2 KB where the loader would and ndmreset
        set head [lrange $img 0 [expr {($len < $RVB_CHUNK ? $len : $RVB_CHUNK) - 1}]]
        write_memory $RVB_CODE 32 [rvb_words $head]
        reset run
        echo "flashed and running ($len bytes, CRC ok)"
    } else {
        echo "flashed and verified ($len bytes, CRC ok); chip left halted,"
        echo "pulse the reset pin (or: reset run) to boot it"
    }
}
