# RV_Boot: a small RISC-V chip you can read

RV_Boot is a complete, open-source RISC-V microcontroller written to be
read and learned from. All of it is plain Verilog-2001 that you can follow
from the reset pin to "Hello, world!" on the serial port: the CPU, its
memory, its peripherals, its debug port and the boot loader. It goes all
the way to a chip layout on a 7 nm predictive process with open tools.

- **A real pipelined CPU.** RVP_CORE is a 6-stage, in-order RV32I pipeline
  (IF1 IF2 ID EX MEM WB) with forwarding, branch prediction, multiply,
  atomics (LR/SC and the AMOs), bit manipulation and precise traps.
- **Machine mode, done properly.** Exceptions (illegal instruction,
  misaligned and faulting loads and stores, misaligned jumps, fetch
  faults, ECALL, EBREAK), interrupts (timer, software, external) with
  mtvec, mepc, mcause, mtval, mstatus, mie and mip, WFI and MRET.
- **Boot in one page of logic.** At power-up RV_SPI_LOADER reads the first
  2 KB of an SPI flash straight into the code SRAM and starts the CPU.
  No header, no checks: put a program in the flash and it runs.
- **Peripherals to play with.** Two UARTs, SPI, 16 GPIO, a timer, an
  interrupt controller, a watchdog and a two-channel DMA (memory copy and
  fill, SPI flash read, program and erase, SPI port transfers, CRC-16).
- **JTAG debug.** A RISC-V debug module (debug spec 0.13): halt, step,
  read and write registers and memory, two hardware breakpoints.
- **Tested.** Every block has a self-checking test bench, and two
  programs run on the whole board in simulation (see Tests).
- **To silicon.** A LibreLane flow for the sub10 7 nm predictive PDK, with
  the two SRAM macros placed so their data pins face the core.

## The chip

```
             SPI flash ──► RV_SPI_LOADER ──► code SRAM 2 KB ◄── fetch ──┐
                                                                         │
   JTAG ──► debug module ──┐                                       RVP_CORE
                           ├──► bus arbiter ──► RV_BUS ──┬── code SRAM (load/store)
                 RV_DMA ───┘         ▲                   ├── data SRAM 2 KB
                                     └── RVP_CORE        ├── timer
                                                         └── IO: GPIO, UART0, UART1,
                                                             SPI, DMA, IRQ, watchdog
```

Memory map

| Address | What |
|---|---|
| 0x0000_0000 | code SRAM, 2 KB, filled from the flash at boot; code runs only here |
| 0x0001_0000 | data SRAM, 2 KB |
| 0x0200_0000 | timer: msip +0x0, mtimecmp +0x4000, mtime +0xBFF8 |
| 0x1000_0000 | GPIO (IRQ line 0) |
| 0x1000_1000 | UART0 (IRQ line 1) |
| 0x1000_2000 | UART1 (IRQ line 2) |
| 0x1000_3000 | SPI (IRQ line 3) |
| 0x1000_4000 | DMA (IRQ line 4) |
| 0x1000_6000 | interrupt controller |
| 0x1000_7000 | watchdog (IRQ line 5) |

Each block's file starts with a comment that describes it, its registers
and its timing. Good places to start: `rtl/RV_SOC.v` (how it all connects),
`rtl/RV_SPI_LOADER.v` (the boot), `rtl/RVP_CORE.v` (the pipeline).

## Layout

| Folder | What |
|---|---|
| `rtl/` | the chip: one block per file |
| `models/` | simulation model of the SRAM macro |
| `tb/` | test benches; `tb/ref/` reference models some of them compare with |
| `firmware/` | `hello.S` (hello world) and `traps.S` (the trap test), linker script, Makefile |
| `tools/` | `mk_flash.py`, which makes a flash image from a program |
| `flow/` | LibreLane layout flow for the sub10 7 nm PDK |

## Quick start

You need Icarus Verilog (iverilog, vvp), a RISC-V GNU toolchain
(`riscv64-unknown-elf-gcc`) and Python 3. Verilator is optional, for lint.

```sh
./run_tests.sh            # builds the firmware, runs every test bench
./run_tests.sh RV_HELLO   # just the hello world board test
```

Your own program: write it in `firmware/` (start from `hello.S`), add it to
the Makefile and make a flash image; the code must fit in 2 KB and start
at address 0. Write the `.bin`, padded by `tools/mk_flash.py`, to a SPI
NOR flash from address 0.

## Tests

`./run_tests.sh` runs every bench; each ends with a PASS or FAIL line.

- **RV_HELLO**: the whole board boots from the flash model. It checks
  that the CPU is held in reset while the loader works, that the code
  SRAM matches the flash word for word, and that UART0 sends exactly
  "Hello, world!\r\n".
- **RV_TRAPS**: the whole board runs `firmware/traps.S`, which makes every
  exception and the timer interrupt happen and checks mcause, mepc and
  mtval for each.
- **RV_JTAG_FLASH**: the whole board gets a new program written into its
  SPI flash over the JTAG pins, with no code on the chip taking part
  (see below), and boots it.
- **Block benches**: ALU, multiplier, CRC unit, register file, decoder,
  execute and memory units (against reference models), bus, bus arbiter,
  IO decode, DMA, timer, interrupt controller, GPIO, UART, SPI, JTAG TAP
  and DTM.

## Flashing over JTAG

The chip needs no software update path: the debugger can rewrite the
SPI flash by itself. The debug module is a bus master (RV_BUS_ARB:
core, DMA or debugger), so over JTAG one can halt the core, stage an
image in the data SRAM through the system bus, and drive the DMA's
ERASE and FLASH_PG registers to write the flash — the DMA's CRC-16
hardware then verifies both the program pass and a full read-back. The
core sits parked on a spin stub the whole time (while it is halted the
debugger owns the bus, so the DMA is let run with the core spinning
harmlessly instead).

`tools/openocd/jtag_flash.tcl` does this with OpenOCD (0.12+, any
adapter), and `tb/RV_JTAG_FLASH_tb.v` is the same sequence proven
against the RTL, bit by bit on the JTAG pins:

```sh
openocd -f interface/ftdi/<your adapter>.cfg -f tools/openocd/rv_boot.cfg \
        -f tools/openocd/jtag_flash.tcl \
        -c "rvb_flash firmware/hello_flash.hex" -c shutdown
```

JTAG is GPIO 12 to 15 while the i_Debug_En strap is high (RV_CHIP's
header has the pin order). Only the reset pin re-runs the boot loader;
`rvb_flash <image> run` also copies the first 2 KB into the code SRAM
and issues ndmreset, so the new image runs with no reset pin at all.

## Layout flow

`flow/config.json` is a LibreLane 3 configuration for the sub10 7 nm
predictive PDK (greenpdx/7nm-pdk): an 85 x 63.5 um die at a 5 ns clock
(200 MHz), with the code SRAM at the left edge and the data SRAM at the
right edge, each mirrored so its read/write port faces the core. At
this size the channel between the SRAMs needs congestion relief to
route: synthesis runs its AREA 2 strategy for a smaller netlist, the
placement density target is 50 so cells spread over the whole channel,
the global router reserves 35% of its capacity estimate overall and a
further 10% on M2 and M3 so congestion detours during global routing
instead of reaching the detailed router, wire length repairs start at
100 um instead of 60, and the clock tree uses larger sink clusters.
Cutting the die below about 63 um fails in one spot: the wire and
max-cap repair buffers for the nets that cross the channel all legalize
into the same few rows at mid channel, and the detailed router cannot
resolve the pileup. The PDK's
`PTM7.RemoveCTSDelayBuffers` step needs the PDK's plugin folder on
PYTHONPATH. The 7 nm process is predictive: no fab makes it.

The layout uses `flow/RV_REGFILE.v`, a register file of plain enabled
flip-flops, in place of `rtl/RV_REGFILE.v`: the sub10 library keeps its
latch out of synthesis and has no timed clock gate, so the clock gated
register file is for simulation only.

Signed off at 5 ns over the three corners (ss 0.585 V 100 C, tt, ff):
setup slack +2.81 ns (+3.63 ns between registers; the worst path is an
input to output path under the 20% IO delay constraint), hold slack
+0.004 ns, no setup or hold violation at any corner, routing DRC 0
(converged at the 32nd iteration), LVS clean, 0 antenna violations,
99.5 k instances. This run includes the DMA's triggered SPI_MEM bursts
(the sensor-clocked recorder) on the same die: about a thousand more
instances than the v1.0.0 die, absorbed without giving up any area.
The v1.0.0 tag marks the layout run before them.

`docs/layout/index.html` shows the result: the full die with pan and
zoom, a module map with every placed cell colored by the block it
belongs to (pipeline stages, register file, DMA, peripherals), and
detail crops of the SRAM ports, core logic and pin ring.

## License

Apache License 2.0, see `LICENSE`.
