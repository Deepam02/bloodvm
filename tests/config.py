"""Prints a VM configuration for the integration tests and creates its disk.

Usage: config.py DIR KERNEL INITRD CPUS [GUEST_DIR]
"""
import json
import os
import sys

work, kernel, initrd, cpus = sys.argv[1:5]
seen_as = sys.argv[5] if len(sys.argv) > 5 else work
disk = bytearray(4 << 20)
disk[:16] = b"BLOODVM-DISK-OK\n"
with open(f"{work}/disk.img", "wb") as out:
    out.write(disk)
# The serial number is what `stat` says about the image, wherever the monitor runs.
stat = os.stat(f"{work}/disk.img")
serial = f"{stat.st_dev}{stat.st_rdev}{stat.st_ino}"[:20] if seen_as == work else "SERIAL"
json.dump({
    "boot-source": {
        "kernel_image_path": kernel, "initrd_path": initrd,
        "boot_args": f"console=ttyS0 reboot=k panic=1 quiet t.cpus={cpus} t.disk={len(disk) // 512} t.serial={serial}",
    },
    "drives": [{"drive_id": "data", "is_root_device": False, "is_read_only": False,
                "path_on_host": f"{seen_as}/disk.img"}],
    "machine-config": {"vcpu_count": int(cpus), "mem_size_mib": 256},
    "entropy": {},
    "vsock": {"guest_cid": 3, "uds_path": f"{seen_as}/v.sock"},
}, sys.stdout)
