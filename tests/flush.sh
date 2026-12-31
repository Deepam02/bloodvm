#!/bin/sh
# Checks guests that flush a Writeback drive over and over: how long their CPU
# stands still next to Firecracker, and that nothing is lost or answered twice when
# the disk is reset, the drive gets another file, or the VM is paused, copied and
# restored meanwhile. In the nested host each write to the disk takes 100 ms; another
# machine uses the disk it has. Usage: tests/flush.sh [ROUNDS]
# OTHER=path measures another BloodVM build too.
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
rounds=${1:-3}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
tools/cross/clang --target=$ARCH-linux-musl -static -O2 -s tests/guest/flush.c -o "$work/init"
python3 -I tools/nested/mkcpio.py "$work/initrd" dev=@dir proc=@dir sys=@dir dev/console=@node:5:1 init="$work/init"
module drivers/md/dm-mod "$work/dm-mod.ko"
module drivers/md/dm-delay "$work/dm-delay.ko"
module drivers/block/loop "$work/loop.ko"
tools/cross/clang --target=$ARCH-linux-musl -static -O2 -s tests/slow_disk.c -o "$work/slow_disk"
{ echo "pci=${PCI:-}"; echo "rounds=$rounds monitors='bloodvm ${OTHER:+other} firecracker'"; cat <<'S'
expect() { name=$1; shift; if "$@"; then echo "ok $name"; else echo "not ok $name"; fi; }
# Files on the machine's own disk, if it has one: `/tmp` is memory.
mkdir -p /guest/w; cd /guest/w
drive=/guest/w/disk size=8 mib=0 slow=0
[ -n "$IN_CHROOT" ] && size=64 mib=16
for f in disk other copy; do dd if=/dev/zero of=$f bs=1M count=$size 2> /dev/null; done
if [ -s /guest/dm-delay.ko ]; then
  for m in loop dm-mod dm-delay; do insmod /guest/$m.ko; done
  [ -e /dev/loop0 ] || mknod /dev/loop0 b 7 0; losetup /dev/loop0 disk
  drive=$(/guest/slow_disk /dev/loop0 $((size * 2048)) 100) slow=1
fi
# config MODE [MORE]
config() { echo '{"boot-source": {"kernel_image_path": "/guest/Image", "initrd_path": "/guest/flush-initrd",
  "boot_args": "console=ttyS0 reboot=k panic=1 quiet MODE='$1' SLOW='$slow' '${2:-}'"},
 "machine-config": {"vcpu_count": 1, "mem_size_mib": 256},
 "drives": [{"drive_id": "a", "is_root_device": false, "cache_type": "Writeback", "path_on_host": "'$drive'"}]}'; }

config freeze MIB=$mib > slow.json
# Where a flush does nothing, only the way to it counts.
dd if=/dev/zero of=/tmp/fast bs=1M count=$size 2> /dev/null
slow_drive=$drive; drive=/tmp/fast; config freeze > fast.json; drive=$slow_drive
for n in $(seq $rounds); do for disk in slow fast; do for monitor in $monitors; do
  timeout 20 $monitor --no-api --config-file $disk.json < /dev/null 2>&1 | tr -d '\r' | grep -aE '^(flush|not ok)|rror|anic|forbidden' | sed "s/^/[$n $monitor $disk] /"
done; done; done

# This guest finds the registers of virtio-mmio by itself.
if [ -z "$pci" ]; then
  config ring > ring.json
  timeout 60 bloodvm --no-api --config-file ring.json < /dev/null > ring.log 2>&1
  expect ring-exit test $? = 0
  tr -d '\r' < ring.log | grep -aE '^(ok|not ok)|rror|anic|forbidden|guest done'
  expect ring-done grep -aq 'guest done' ring.log
fi

request() { printf '%s %s HTTP/1.1\r\nContent-Length: %s\r\n\r\n%s' "$2" "$3" "${#4}" "$4" | { cat; usleep 30000; } | timeout 20 nc local:$1.sock | head -1 | cut -d' ' -f2; }
# What a drive holds, but for its end, which can't be read on the slow disk.
contents() { dd if=$drive bs=64k count=$((size * 16 - 1)) 2> /dev/null; }
count() { tr -d '\r' < $1.log | sed -n 's/^count \([0-9][0-9]*\)$/\1/p' | tail -1; }
# goes_on NAME FROM: the guest finishes two more flushes.
goes_on() { for _ in $(seq 100); do at=$(count $1); [ "${at:-0}" -gt $(($2 + 2)) ] && return 0; usleep 50000; done; echo "$1 stands at ${at:-0}, was at $2"; tail -5 $1.log; return 1; }
clean() { ! grep -aE 'not ok|forbidden|I/O error|not a head|Oops|panic:' $1.log; }
files() { ls /proc/$pid/fd | wc -l; }

config load "MIB=$mib VERIFY=1" > load.json
bloodvm --api-sock vm.sock --config-file load.json < /dev/null > vm.log 2>&1 & pid=$!
expect load-runs goes_on vm 0
lost=0 copies=12
# There are no snapshots with PCI yet.
[ -z "$pci" ] || copies=0
for n in $(seq $copies); do
  usleep $((n * 17000 % 100000))
  [ "$(request vm PATCH /vm '{"state": "Paused"}')" = 204 ] || echo "not ok pause"
  paused_at=$(count vm); sum=$(contents | md5sum)
  [ "$(request vm PUT /snapshot/create '{"snapshot_path": "state", "mem_file_path": "memory"}')" = 204 ] || echo "not ok create"
  contents | dd of=copy conv=notrunc bs=64k 2> /dev/null
  [ "$sum" = "$(contents | md5sum)" ] && [ "$paused_at" = "$(count vm)" ] || echo "not ok paused-disk-stands-still"
  request vm PATCH /vm '{"state": "Resumed"}' > /dev/null
  rm -f clone.sock
  # Loaded paused at times: what the device still has to do must not wait for the resume.
  bloodvm --api-sock clone.sock < /dev/null > clone.log 2>&1 & clone=$!
  until [ -S clone.sock ]; do usleep 10000; done
  [ "$(request clone PUT /snapshot/load '{"snapshot_path": "state", "mem_backend": {"backend_path": "memory", "backend_type": "File"}, "resume_vm": '$([ $((n % 2)) = 0 ] && echo true || echo false)', "drive_overrides": [{"drive_id": "a", "path_on_host": "copy"}]}')" = 204 ] || echo "not ok load"
  request clone PATCH /vm '{"state": "Resumed"}' > /dev/null
  goes_on clone "$paused_at" && clean clone && goes_on vm "$paused_at" || lost=1
  kill $clone; wait $clone 2> /dev/null
done
expect snapshots-while-flushing test $lost = 0
expect load-is-clean clean vm
kill $pid; wait $pid 2> /dev/null

config load MIB=$mib > swap.json
bloodvm --api-sock swap.sock --config-file swap.json < /dev/null > swap.log 2>&1 & pid=$!
expect swap-runs goes_on swap 0
before=$(files)
for n in $(seq 20); do
  usleep $((n * 13000 % 70000))
  [ $((n % 2)) = 1 ] && new=/guest/w/other || new=$drive
  [ "$(request swap PATCH /drives/a '{"drive_id": "a", "path_on_host": "'$new'"}')" = 204 ] || echo "not ok patch"
done
expect flushes-go-on-after-swaps goes_on swap "$(count swap)"
request swap PATCH /vm '{"state": "Paused"}' > /dev/null
expect old-files-are-closed test "$(files)" = "$before"
expect swap-is-clean clean swap
kill $pid; wait $pid 2> /dev/null
echo finished
S
} > "$work/script"
L1_MIB=2048 tools/nested/run.sh "$work/script" $((90 + rounds * 36)) guest/flush-initrd="$work/initrd" guest/slow_disk="$work/slow_disk" \
  guest/dm-mod.ko="$work/dm-mod.ko" guest/dm-delay.ko="$work/dm-delay.ko" guest/loop.ko="$work/loop.ko" ${OTHER:+bin/other="$OTHER"} > "$work/out" 2>&1
[ -z "${VERBOSE:-}" ] || cat "$work/out"
grep -aE '^(ok|not ok|finished|vm stands|clone stands|swap stands)|not ok|forbidden|rror' "$work/out" || true
python3 -I - "$work/out" <<'P' || { echo FAIL; exit 1; }
import collections, re, statistics, sys
runs = collections.defaultdict(list)
for line in open(sys.argv[1], errors="replace"):
    m = re.match(r"\[\d+ (\w+) (\w+)\] flush (\w+) (\d+) (\d+) (\d+) (\d+)", line)
    if m: runs[m[2], m[3], m[1]].append([int(x) for x in m.groups()[3:]])
print("worst standstill of a spinning CPU, worst lateness of a 1 ms timer, and time per flush, in ms")
for (disk, what, monitor), got in sorted(runs.items()):
    print(f"  {disk} {what:5} {monitor:11} median {statistics.median(g[0] for g in got) / 1e3:7.2f}  runs", *(f"{g[0] / 1e3:.2f}" for g in got),
          f" flush {statistics.median(g[3] for g in got) / 1e3:.3f}, {got[0][2]} in 2 s")
worst = lambda m: statistics.median(g[0] for (disk, _, n), all in runs.items() if n == m and disk == "slow" for g in all)
# A flush takes 100 ms or more on the slow disk.
sys.exit(not runs or worst("bloodvm") > max(20000, 3 * worst("firecracker")))
P
grep -q '^finished' "$work/out" && ! grep -q 'not ok' "$work/out" && echo PASS || { echo FAIL; exit 1; }
