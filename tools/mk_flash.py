#!/usr/bin/env python3
"""Make the flash image: the program binary padded to the code SRAM size.

    mk_flash.py hello.bin hello_flash.hex [--bytes 2048]

The output has one byte per line in hex, for $readmemh in RV_SPI_FLASH.
Write the same bytes (the .bin, padded) to a real SPI flash from address 0.
"""
import argparse, sys

p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
p.add_argument("bin")
p.add_argument("hex")
p.add_argument("--bytes", type=int, default=2048, help="code SRAM size")
a = p.parse_args()
data = open(a.bin, "rb").read()
if len(data) > a.bytes:
    sys.exit(f"{a.bin}: {len(data)} bytes, more than the {a.bytes} byte code SRAM")
data += bytes(a.bytes - len(data))
with open(a.hex, "w") as f:
    f.writelines(f"{b:02x}\n" for b in data)
print(f"{a.hex}: {a.bytes} bytes, program {len(data.rstrip(bytes(1)))} bytes")
