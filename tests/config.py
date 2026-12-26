"""Prints a VM configuration for the integration tests and creates its disk.

Usage: config.py DIR KERNEL INITRD CPUS [GUEST_DIR]
"""
import json
import sys

work, kernel, initrd, cpus = sys.argv[1:5]
seen_as = sys.argv[5] if len(sys.argv) > 5 else work
disk = bytearray(4 << 20)
disk[:16] = b"BLOODVM-DISK-OK\n"
with open(f"{work}/disk.img", "wb") as out:
    out.write(disk)
json.dump({
    "boot-source": {
        "kernel_image_path": kernel, "initrd_path": initrd,
        "boot_args": f"console=ttyS0 reboot=k panic=1 quiet t.cpus={cpus} t.disk={len(disk) // 512}",
    },
    "drives": [{"drive_id": "data", "is_root_device": False, "is_read_only": False,
                "path_on_host": f"{seen_as}/disk.img"}],
    "machine-config": {"vcpu_count": int(cpus), "mem_size_mib": 256},
    "entropy": {},
}, sys.stdout)
