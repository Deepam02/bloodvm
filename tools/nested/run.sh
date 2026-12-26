#!/bin/sh
# Boots a Linux/KVM host inside BloodVM on this Mac and runs SCRIPT in it.
# Usage: tools/nested/run.sh SCRIPT [SECONDS] [DEST=SRC ...]; prints what the script printed.
set -eu
cd "$(dirname -- "$0")/../.."
script=$1; limit=${2:-20}; shift; [ $# -eq 0 ] || shift
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
N=.assets/nested
python3 -I tools/nested/mkcpio.py "$work/l1.cpio" bin=@dir dev=@dir proc=@dir sys=@dir tmp=@dir guest=@dir \
  dev/console=@node:5:1 bin/busybox=$N/bb/bin/busybox.static init=tools/nested/init run.sh="$script" \
  bin/bloodvm=.build/bloodvm-aarch64 bin/firecracker=.assets/firecracker/firecracker-v1.19.0-aarch64 \
  guest/Image=.assets/guest/vmlinux-6.1.188 guest/initrd=.assets/guest/initramfs.cpio "$@"
cat > "$work/l1.json" <<J
{"boot-source": {"kernel_image_path": "$PWD/$N/Image", "initrd_path": "$work/l1.cpio", "boot_args": "console=ttyS0 reboot=k panic=1 loglevel=4 ${L1_ARGS:-}"},
 "drives": [], "machine-config": {"vcpu_count": ${L1_CPUS:-4}, "mem_size_mib": ${L1_MIB:-1536}}, "entropy": {}}
J
.build/bloodvm --no-api --config-file "$work/l1.json" --nested < /dev/null > "$work/log" 2>&1 & vm=$!
( sleep "$limit"; kill $vm ) > /dev/null 2>&1 & timer=$!
wait $vm || true
kill $timer 2>/dev/null || true; wait $timer 2>/dev/null || true
tr -d '\r' < "$work/log"
