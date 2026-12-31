#!/bin/sh
# Compares how much of a guest's serial output passes a rate limiter in BloodVM
# and in Firecracker, also in a restored guest, on Linux/KVM in a nested host.
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
printf '#!/bin/busybox sh\nexec /bin/busybox yes > /dev/console\n' > "$work/init"; chmod +x "$work/init"
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir dev/console=@node:5:1 bin/busybox="$BUSYBOX" init="$work/init"
cat > "$work/script" <<'S'
. /guest/api-client; sock=/tmp/sock
expect() { name=$1; shift; if "$@"; then echo "ok $name"; else echo "not ok $name"; fi; }
begin() { rm -f $sock /tmp/$v.metrics; : > /tmp/$v.metrics; $v --api-sock $sock --metrics-path /tmp/$v.metrics < /dev/null > /tmp/$v.out 2>&1 & pid=$!; usleep 200000; }
dropped() { req PUT /actions '{"action_type": "FlushMetrics"}' > /dev/null; grep -o 'rate_limiter_dropped_bytes":[0-9]*' /tmp/$v.metrics | cut -d: -f2 | awk '{n += $1} END {print n}'; }
for v in bloodvm firecracker; do
  begin; rm -f /tmp/$v.serial
  req PUT /boot-source '{"kernel_image_path": "/guest/Image", "initrd_path": "/guest/yes-initrd", "boot_args": "console=ttyS0 reboot=k panic=1 i8042.dumbkbd"}' > /dev/null
  # It takes ten hours to refill.
  req PUT /serial "{\"serial_out_path\": \"/tmp/$v.serial\", \"rate_limiter\": {\"size\": 3000, \"one_time_burst\": 500, \"refill_time\": 36000000}}"
  req PUT /actions '{"action_type": "InstanceStart"}' > /dev/null; sleep 1
  expect $v-passes-what-may test $(wc -c < /tmp/$v.serial) = 3500
  expect $v-counts-the-rest test "$(dropped)" -gt 1000
  req PATCH /vm '{"state": "Paused"}' > /dev/null
  req PUT /snapshot/create '{"snapshot_path": "/tmp/state", "mem_file_path": "/tmp/mem"}' | sed -n 2p
  kill -9 $pid; wait $pid 2>/dev/null
  begin; rm -f /tmp/$v.serial
  req PUT /serial "{\"serial_out_path\": \"/tmp/$v.serial\", \"rate_limiter\": {\"size\": 70, \"refill_time\": 36000000}}" | sed -n 2p
  req PUT /snapshot/load '{"snapshot_path": "/tmp/state", "mem_backend": {"backend_type": "File", "backend_path": "/tmp/mem"}, "resume_vm": true}' | sed -n '2p;/fault/p'; sleep 1
  expect $v-limits-a-restored-guest test "$(wc -c < /tmp/$v.serial)" = 70
  kill -9 $pid; wait $pid 2>/dev/null; rm -f /tmp/state /tmp/mem
done
echo finished
S
tools/nested/run.sh "$work/script" 60 guest/api-client=tests/guest/api-client guest/yes-initrd="$work/initrd" > "$work/out"
grep -aE '^(ok|not ok|finished|HTTP|\{)' "$work/out" || true
grep -q '^finished' "$work/out" && ! grep -q '^not ok' "$work/out" && echo PASS || { echo FAIL; exit 1; }
