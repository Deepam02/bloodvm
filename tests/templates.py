#!/usr/bin/env python3
"""Compares a named CPU template with Firecracker's, by what both do to the same
registers. Usage: tests/templates.py OURS THEIRS, both JSON files."""
import json, random, sys

def changes(path):
    """Every change as (register, mask, value), in order."""
    template, out = json.load(open(path)), []
    def bits(text):
        text = text.removeprefix("0b").replace("_", "")
        return int("0" + "".join("0" if c == "x" else "1" for c in text), 2), int("0" + text.replace("x", "0"), 2)
    for leaf in template.get("cpuid_modifiers", []):
        where = int(leaf["leaf"], 16), int(leaf["subleaf"], 16)
        out.append((where + ("flags",), 0xffffffff, leaf["flags"]))
        out += [(where + (m["register"],), *bits(m["bitmap"])) for m in leaf["modifiers"]]
    for m in template.get("msr_modifiers", []) + template.get("reg_modifiers", []):
        out.append((int(m["addr"], 16), *bits(m["bitmap"])))
    assert set(template) <= {"cpuid_modifiers", "msr_modifiers", "reg_modifiers"}, set(template)
    return out

ours, theirs = changes(sys.argv[1]), changes(sys.argv[2])
registers = sorted({c[0] for c in ours + theirs}, key=str)
def apply(all, registers):
    out = dict(registers)
    for where, mask, value in all: out[where] = out[where] & ~mask | value
    return out
source = random.Random(1)
samples = [lambda: 0, lambda: 2**128 - 1] + [lambda: source.getrandbits(128)] * 1000
for sample in samples:
    host = {r: sample() for r in registers}
    a, b = apply(ours, host), apply(theirs, host)
    for r in registers:
        if a[r] != b[r]: sys.exit(f"FAIL {r}: {host[r]:x} becomes {a[r]:x}, not {b[r]:x}")
print(f"{len(registers)} registers change alike")
