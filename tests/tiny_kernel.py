"""Writes an arm64 kernel Image that prints one byte on the serial port and stops.

tests/launch.c times how long a monitor takes to get that far.
"""
import struct
import sys

code = struct.pack("<5I",
    0xD2A80001,  # mov x1, #0x40000000
    0x91400821,  # add x1, x1, #2, lsl #12     (the UART at 0x40002000)
    0x52800020,  # mov w0, #1
    0x39000020,  # strb w0, [x1]
    0x14000000)  # b .
# Documentation/arch/arm64/booting.rst: branch over the header, text offset,
# image size, flags, three reserved words, magic, PE offset.
header = struct.pack("<2I6Q4sI", 0x14000010, 0, 0, 4096, 0xA, 0, 0, 0, b"ARM\x64", 0)
open(sys.argv[1], "wb").write((header + code).ljust(4096, b"\0"))
