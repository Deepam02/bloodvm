"""The processor a guest sees under BloodVM and under Firecracker.

Usage: cpu.py cases ARCH DIR writes the VMs to compare, one configuration each.
cpu.py compare ARCH TRANSCRIPT compares what tests/guest/cpu.c found in them, and
the answers to tests/guest/cpu-requests.
"""
import json
import sys

# What differs and why. "*" stands for every CPU.
KNOWN = {
    ("cpuid", "*", "b", "1"): "Firecracker leaves room for 64 vCPUs, BloodVM for 32",
}
# Firecracker links a vCPU to the caches of levels 2 and 3 if other vCPUs describe
# those. Linux renames the second of two properties with one name.
DOUBLE = "/next-level-cache#1"
# Requests with answers that may differ, by what they contain.
KNOWN_ANSWERS = {
    "PUT /cpu-config []": "serde takes a list for a template without changes",
    '{"foo":': "Firecracker lists the known fields",
    '{"foo": 1}': "Firecracker lists the known fields",
    '"cpuid_modifiers": []': "Firecracker lists the known fields",
    '"reg_modifiers": []': "Firecracker lists the known fields",
}
# Registers that change all the time: the time stamp counter, its deadline and
# the local APIC's.
moving = lambda index: index in (0x10, 0x6e0) or 0x800 <= index < 0x900


def bits(width=32, **named):
    """A bitmap: bit numbers and what they become, as b3=1."""
    given = {int(k[1:]): v for k, v in named.items()}
    return "0b" + "".join(str(given.get(i, "x")) for i in reversed(range(width)))


def leaf(number, subleaf=0, flags=0, **registers):
    return {"leaf": hex(number), "subleaf": hex(subleaf), "flags": flags,
            "modifiers": [{"register": r, "bitmap": b} for r, b in registers.items()]}


# Hides AVX2 and more, sets a bit, and tries to change what the monitor decides itself.
TEMPLATE = {
    "kvm_capabilities": ["!1", "9"],
    "cpuid_modifiers": [
        leaf(0, eax="0b" + "0" * 27 + "10000", ebx="0b" + "1" * 32),
        leaf(1, eax=bits(b0=1, b1=1), ebx="0b" + "1" * 32, ecx=bits(b2=0, b5=0, b12=0, b15=1, b31=0), edx=bits(b28=0)),
        leaf(7, 0, 1, ebx=bits(b5=0, b9=1, b29=0), edx=bits(b29=1)),
        leaf(0xd, 1, 1, eax=bits(b1=0, b3=0)),
        leaf(0x80000001, ecx=bits(b2=0, b23=1), edx=bits(b26=0)),
        leaf(0x80000002, eax="0b0100000101000001"),
        leaf(0x80000005, ecx="0b" + "1" * 32),
        leaf(0x80000006, ecx="0b" + "1" * 32, edx="0b" + "1" * 32),
        leaf(0x80000008, ebx=bits(b0=0, b9=0), ecx="0b" + "1" * 32),
    ],
    "msr_modifiers": [
        {"addr": "0x8b", "bitmap": bits(64, b0=1, b40=1)},
        {"addr": "0x8b", "bitmap": bits(64, b1=1)},
        {"addr": "0x1a0", "bitmap": bits(64, b0=0)},
    ],
}


# Hides instructions, adds pointer authentication and renames the processor.
ARM_TEMPLATE = {
    "kvm_capabilities": ["171", "172"],
    "vcpu_features": [{"index": 0, "bitmap": "0b11xxxxx"}],
    "reg_modifiers": [
        {"addr": "0x603000000013c030", "bitmap": "0b0000" + "x" * 32},
        {"addr": "0x603000000013c031", "bitmap": "0b0000" + "x" * 44},
        {"addr": "0x603000000013c000", "bitmap": bits(64, b0=1)},
    ],
}


def again(arch):
    """The VMs of tests/guest/cpu-again: one to restore, and one that can't be saved."""
    template = {**(TEMPLATE if arch == "x86_64" else ARM_TEMPLATE)}
    refused = {**template}
    if arch == "x86_64":
        refused["msr_modifiers"] = [{"addr": "0x10a", "bitmap": "x"}]
    else:
        del template["vcpu_features"]
    return {name: {"machine-config": {"vcpu_count": 2, "mem_size_mib": 256}, "cpu-config": t} for name, t in (("again", template), ("refused", refused))}


def cases(arch):
    vm = lambda cpus, smt=False, **more: {"machine-config": {"vcpu_count": cpus, "mem_size_mib": 256, "smt": smt}, **more}
    if arch != "x86_64":
        return {"one": vm(1), "four": vm(4), "template": vm(2, **{"cpu-config": ARM_TEMPLATE})}
    return {"one": vm(1), "four": vm(4), "smt": vm(4, True), "template": vm(2, True, **{"cpu-config": TEMPLATE})}


def write(arch, to):
    named = {f"case-{name}": vm for name, vm in cases(arch).items()}
    for name, vm in {**named, **again(arch)}.items():
        vm |= {"drives": [], "boot-source": {"kernel_image_path": "/guest/Image", "initrd_path": "/guest/cpu-initrd",
                                             "boot_args": "console=ttyS0 reboot=k panic=1 quiet" + " -- again" * (name not in named)}}
        with open(f"{to}/{name}.json", "w") as out:
            json.dump(vm, out)


def load(path):
    """What the guests saw, and what each monitor answered, by request."""
    runs, run, answers, asked = {}, None, {}, None
    # A VM that describes itself again and again has a new entry for each time.
    empty = lambda: {"seen": {}, "end": "no end"}
    for line in open(path, errors="replace"):
        words = line.split()
        if line.startswith("--- "):
            asked = answers.setdefault(words[1], [])
        elif line.startswith(">>> ") and run is None:
            asked.append([line.strip()])
        elif not line.startswith("=== ") and run is None:
            # The rest of the headers names the server or follows from the text.
            if asked and line.startswith(("HTTP", "{", "status", "Invalid JSON", "File operation", "System configuration", "Kvm error")): asked[-1].append(line.strip())
        if line.startswith("=== "):
            run = runs.setdefault(words[2], {}).setdefault(words[1], empty())
            run["rounds"], run["refusal"] = [], ""
        elif line.startswith("stolen "):
            run["rounds"].append((run["seen"], int(words[1])))
            run["seen"] = {}
        elif run is not None and line.startswith('{"fault_message"'):
            run["refusal"] += line
        elif words[:1] in (["cpuid"], ["msr"], ["reg"], ["file"]):
            size = {"cpuid": 4, "msr": 3, "reg": 3, "file": 2}[words[0]]
            if words[0] != "msr" or not moving(int(words[2], 16)):
                run["seen"][tuple(words[:size])] = " ".join(words[size:])
        elif line.startswith("described "):
            run["end"] = line.strip()
    return runs, answers


def compare(arch, path):
    (runs, answers), good = load(path), True
    ours, theirs = answers["bloodvm"], answers["firecracker"]
    for a, b in zip(ours, theirs):
        if a != b and not any(k in a[0] == b[0] for k in KNOWN_ANSWERS):
            print(*(f"{who} {line[:400]}" for who, lines in (("bloodvm    ", a), ("firecracker", b)) for line in lines), sep="\n")
            good = False
    good &= len(ours) == len(theirs) > 40
    print("ok" if good else "not ok", f"requests ({len(ours)} answers)")
    for name in cases(arch):
        ours, theirs = runs[name]["bloodvm"], runs[name]["firecracker"]
        a, b = ours["seen"], theirs["seen"]
        unexpected = [k for k in sorted({*a, *b}) if a.get(k) != b.get(k) and (k[0], "*", *k[2:]) not in KNOWN and not k[1].endswith(DOUBLE)]
        for k in unexpected:
            print(" ".join(k), "| bloodvm", a.get(k), "| firecracker", b.get(k))
        fine = not unexpected and ours["end"] == theirs["end"] != "no end" and len(a) > 20
        print("ok" if fine else "not ok", name, f"({len(a)} answers)", ours["end"])
        good &= fine
    first, second, refused = (runs["again"][k] for k in ("first", "second", "refused"))
    rounds = first["rounds"] + second["rounds"]
    changed = {k: v for seen, _ in rounds[1:] for k, v in seen.items() if rounds[0][0].get(k) != v}
    for k, v in changed.items():
        print(" ".join(k), "| was", rounds[0][0].get(k), "| became", v)
    stolen = [ticks for _, ticks in rounds]
    fine = not changed and first["refusal"] == second["refusal"] == "" and len(first["rounds"]) > 1 < len(second["rounds"])
    fine &= all(a < b for a, b in zip(stolen, stolen[1:])) and "CPU template that changes" in refused["refusal"]
    print("ok" if fine else "not ok", "snapshot, with time stolen:", *stolen, refused["refusal"].strip())
    good &= fine
    print("PASS" if good else "FAIL")
    return good


if sys.argv[1] == "cases":
    write(*sys.argv[2:])
else:
    sys.exit(not compare(*sys.argv[2:]))
