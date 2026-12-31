#!/bin/sh
# Compares what tools see of the monitor from outside with Firecracker: its log,
# its threads, the signals it survives, its limits, and which devices and command
# line a guest gets. Also checks that a paused VM stands still.
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cat > "$work/extra.sh" <<'S'
echo "seen cmdline $(cat /proc/cmdline)"
for d in /sys/bus/virtio/devices/*; do echo "seen device ${d##*/} $(cat $d/device)"; done
ip addr add 172.16.0.2/24 dev eth0; ip link set eth0 up
ping -c 1 -W 2 172.16.0.1 > /dev/null
echo "seen ready"
sleep 60
S
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir proc=@dir sys=@dir tmp=@dir \
  dev/console=@node:5:1 bin/busybox="$BUSYBOX" init=tests/guest/init extra.sh="$work/extra.sh"
module drivers/net/tun "$work/tun.ko"
python3 -I tests/config.py "$work" /guest/Image /guest/test-initrd 2 /guest |
  sed 's/ t.disk=.*t.memory=1//; s/"is_root_device": false/"is_root_device": true/; s/"entropy"/"network-interfaces": [{"iface_id": "eth0", "host_dev_name": "tap0"}], "entropy"/' > "$work/vm.json"
cat > "$work/script" <<'S'
[ ! -s /guest/tun.ko ] || insmod /guest/tun.ko
ls /dev/net/tun >/dev/null || { mkdir -p /dev/net; mknod /dev/net/tun c 10 200; }
tunctl -t tap0 >/dev/null; ip addr add 172.16.0.1/24 dev tap0; ip link set tap0 up
expect() { name=$1; shift; if "$@"; then echo "ok $name"; else echo "not ok $name"; fi; }
same() { cmp -s /tmp/firecracker.$1 /tmp/bloodvm.$1 || { diff /tmp/firecracker.$1 /tmp/bloodvm.$1 | head -20; false; }; }
for _ in $(seq 100); do echo; done > /tmp/junk
request() { { printf '%s %s HTTP/1.1\r\nHost: x\r\nContent-Length: %d\r\n\r\n%s' "$1" "$2" ${#3} "$3"; usleep ${4:-60000}; } | timeout 20 nc local:/tmp/sock | head -1 | cut -d' ' -f2; }
start() { rm -f /guest/v.sock /tmp/sock /tmp/log; : > /tmp/log; : > /tmp/out; $1 --api-sock /tmp/sock --config-file /guest/vm.json --log-path /tmp/log --level Debug --metrics-path /tmp/metrics < /dev/null > /tmp/out 2>&1 & vm=$!
  for _ in $(seq 100); do grep -q 'seen ready' /tmp/out && break; usleep 50000; done; }

for v in firecracker bloodvm; do
  rm -f /tmp/metrics; : > /tmp/metrics; start $v
  # On x86-64 each device adds its place as it is attached, so the order differs.
  grep -a 'seen cmdline' /tmp/out | tr -d '\r' | tr ' ' '\n' | if [ $(uname -m) = x86_64 ]; then sort; else cat; fi > /tmp/$v.cmdline
  grep -a 'seen device' /tmp/out | tr -d '\r' > /tmp/$v.devices
  cat /proc/$vm/task/*/comm | grep vcpu | sort > /tmp/$v.vcpus
  grep Speculation_Store_Bypass /proc/$vm/status > /tmp/$v.speculation
  request GET /machine-config > /dev/null; request PUT /nonsense '{}' > /dev/null; request GET /vm/config > /dev/null
  # What Firecracker's test harness reads in the log.
  grep -oE '\] (The API server received a \w+ request on "[^"]*"|Total previous API call duration: [0-9]+ us\.$)|Successfully started .*|event_.*' /tmp/log | sed 's/[0-9]* us/N us/' > /tmp/$v.harness
  kill -35 $vm; usleep 100000
  expect "$v-survives-its-kick" test "$(request GET /)" = 200
  kill -9 $vm; wait $vm 2> /dev/null
done
for what in cmdline devices vcpus speculation harness; do expect same-$what same $what; done
expect devices-seen test $(wc -l < /tmp/bloodvm.devices) = 7

# failure NAME ARGUMENTS: both end with the same code and log the same.
failure() {
  name=$1; shift
  for v in firecracker bloodvm; do
    rm -f /tmp/log /tmp/s; : > /tmp/log
    $v --api-sock /tmp/s --log-path /tmp/log "$@" < /dev/null > /tmp/stdout 2> /dev/null; code=$?
    { echo "code $code"; cat /tmp/stdout /tmp/log; } | sed 's/^[^ ]* \[/[/; s/BloodVM/Firecracker/; s/Firecracker v[0-9.]*/Firecracker/; s/fc_api/main/' > /tmp/$v.failure
    # These two are told in our own words, but as the same kind of line.
    [ $name != option ] && [ $name != filter ] || sed -i "s/error: .*/error/" /tmp/$v.failure
  done
  expect "same-$name-failure" same failure
}
config() { printf '{"boot-source":{"kernel_image_path":"/guest/Image","boot_args":"console=ttyS0 panic=1 reboot=k"},"machine-config":{"vcpu_count":%s,"mem_size_mib":256},"drives":[' $1; i=0; while [ $i -lt $2 ]; do [ $i = 0 ] || printf ,; printf '{"drive_id":"d%s","is_root_device":false,"path_on_host":"/guest/disk.img","is_read_only":true}' $i; i=$((i+1)); done; echo ']}'; }
if [ $(uname -m) = x86_64 ]; then most=17; else most=91; fi
config 65 0 > /tmp/vm.json; failure too-many-vcpus --no-api --config-file /tmp/vm.json
for n in 1 2 3; do config 1 $((most + n)) > /tmp/vm.json; failure $n-too-many-devices --no-api --config-file /tmp/vm.json; done
echo '{"drives":[]}' > /tmp/vm.json; failure bad-json --no-api --config-file /tmp/vm.json
config 1 0 | sed 's/Image/disk.img/' > /tmp/vm.json; [ $(uname -m) = x86_64 ] || failure bad-kernel --no-api --config-file /tmp/vm.json
failure option --bogus
failure filter --seccomp-filter /guest/vm.json
config 1 $most > /tmp/vm.json
timeout 20 bloodvm --no-api --config-file /tmp/vm.json < /dev/null > /tmp/out 2>&1
expect most-devices grep -aq 'virtio_blk.*4.00 MiB' /tmp/out
config 64 0 > /tmp/vm.json
timeout 20 bloodvm --no-api --config-file /tmp/vm.json < /dev/null > /tmp/out 2>&1
expect 64-vcpus grep -aq 'Brought up 1 node, 64 CPUs' /tmp/out

# Nothing reaches the memory of a paused guest, and what came meanwhile isn't lost.
rm -f /tmp/metrics; start bloodvm
snapshot() { request PUT /snapshot/create "{\"snapshot_path\": \"/tmp/state\", \"mem_file_path\": \"/tmp/$1\"}" 900000; }
expect pause test "$(request PATCH /vm '{"state": "Paused"}')" = 204
lines=$(wc -l < /tmp/metrics)
expect snapshot test "$(snapshot before)" = 204
for _ in $(seq 20); do nc -u -w 1 172.16.0.2 9 < /tmp/junk > /dev/null 2>&1 & done
ping -c 3 -i 0.2 -W 1 172.16.0.2 > /dev/null 2>&1
ticks() { awk '{ print $14 + $15 }' /proc/$vm/stat; }
used=$(ticks); sleep 2; used=$(($(ticks) - used))
expect paused-uses-no-time test $used -lt 5
expect snapshot-again test "$(snapshot after)" = 204
# Every snapshot tells the guest anew that its vsock connections ended.
changed=$(cmp -l /tmp/before /tmp/after | wc -l); echo "bytes changed while paused: $changed"
expect paused-memory-stands-still test $changed -le 32
expect resume test "$(request PATCH /vm '{"state": "Resumed"}')" = 204
expect alive-after-pause ping -c 3 -i 0.2 -W 2 172.16.0.2
kill -9 $vm
echo finished
S
tools/nested/run.sh "$work/script" 120 guest/test-initrd="$work/initrd" guest/vm.json="$work/vm.json" guest/disk.img="$work/disk.img" guest/pmem.img="$work/pmem.img" guest/tun.ko="$work/tun.ko" > "$work/out"
grep -av '^PING\|^64 bytes\|^$\|packets\|round-trip' "$work/out"
grep -q '^finished' "$work/out" && ! grep -q '^not ok' "$work/out" && echo PASS || { echo FAIL; exit 1; }
