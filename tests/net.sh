#!/bin/sh
# Moves real traffic between a guest and a Linux/KVM host's tap interface, both
# ways, under BloodVM and under Firecracker, first without and then with rate
# limits on every device. Usage: tests/net.sh [BULK_MIB]
set -eu
cd "$(dirname -- "$0")/.."
bulk=${1:-32}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir proc=@dir sys=@dir tmp=@dir \
  dev/console=@node:5:1 bin/busybox=.assets/nested/bb/bin/busybox.static init=tests/guest/init extra.sh=tests/guest/net.sh
gunzip -c .assets/nested/linux/lib/modules/*/kernel/drivers/net/tun.ko.gz > "$work/tun.ko"
# 4 MiB with an MBR whose one partition has PARTUUID b100d001-01.
python3 -I - "$work/root.img" <<'P'
import struct, sys
disk = bytearray(4 << 20)
struct.pack_into("<I", disk, 440, 0xb100d001)
struct.pack_into("<B3sB3sII", disk, 446, 0, b"", 0x83, b"", 2048, 4096)
disk[510:512] = b"\x55\xaa"
open(sys.argv[1], "wb").write(disk)
P
python3 -I tests/net_config.py free "$bulk" > "$work/free.json"
python3 -I tests/net_config.py limited > "$work/limited.json"
cat > "$work/script" <<S
bulk=$bulk
S
cat >> "$work/script" <<'S'
insmod /guest/tun.ko
ls /dev/net/tun >/dev/null || { mkdir -p /dev/net; mknod /dev/net/tun c 10 200; }
tunctl -t tap0 >/dev/null; ip addr add 172.16.0.1/24 dev tap0; ip link set tap0 up
seq 1 300000 > /tmp/blob
result() { if "$@" >/dev/null 2>&1; then echo "ok $name"; else echo "not ok $name"; fi; }
run() {
  nc -l -p 5001 > /tmp/up & nc -l -p 5002 < /tmp/blob & 
  nc -l -p 5003 > /dev/null & { dd if=/dev/zero bs=64k count=$((bulk * 16)) 2>/dev/null | nc -l -p 5004; } &
  { sleep 0.8; name=host-ping; result ping -c 5 -i 0.05 -W 2 172.16.0.2
    for _ in $(seq 200); do nc 172.16.0.2 5005 < /tmp/blob 2>/dev/null && break; usleep 50000; done; } &
  timeout 25 "$@" < /dev/null 2>&1 | tr -d '\r' | grep -aE '^(ok|not ok) |^net-|^bloodvm|guest done|anic|rror'
  name=host-received; result cmp /tmp/blob /tmp/up
  killall nc 2>/dev/null; sleep 0.1
}
for c in free limited; do
  run bloodvm --no-api --config-file /guest/$c.json 2>&1 | sed "s/^/[bloodvm $c] /"
  run firecracker --no-api --config-file /guest/$c.json 2>&1 | sed "s/^/[firecracker $c] /"
done
S
tools/nested/run.sh "$work/script" 110 guest/test-initrd="$work/initrd" guest/tun.ko="$work/tun.ko" guest/root.img="$work/root.img" \
  guest/free.json="$work/free.json" guest/limited.json="$work/limited.json" > "$work/out"
cat "$work/out"
grep -c 'bloodvm.*guest done' "$work/out" | grep -qx 2 && ! grep -q 'bloodvm.*not ok' "$work/out" && echo PASS || { echo FAIL; exit 1; }
