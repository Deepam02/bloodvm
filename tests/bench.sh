#!/bin/sh
# Compares BloodVM's own costs with Firecracker's on nested Linux/KVM:
# the time from launch until the guest's first instructions have printed a byte,
# the time from InstanceStart until then when the VM was configured 50 ms before,
# the time to boot Linux and let it reboot, which ends the monitor,
# and the monitors' memory beside ten booted, idle guests. Default security filters are on
# in both. Usage: tests/bench.sh [RUNS]
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
runs=${1:-60}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 -I tests/tiny_kernel.py "$work/tiny" $ARCH
for p in launch instance; do tools/cross/clang --target=$ARCH-linux-musl -static -O2 -s tests/$p.c -o "$work/$p"; done
# As large as a real kernel, so that loading it costs the same.
python3 -I tests/tiny_kernel.py "$work/large" $ARCH $((36 << 20))
for k in tiny Image; do cat > "$work/$k.json" <<J
{"boot-source": {"kernel_image_path": "/guest/$k", $([ $k = tiny ] || echo '"initrd_path": "/guest/initrd",') "boot_args": "console=ttyS0 reboot=k panic=1 quiet"},
 "drives": [], "machine-config": {"vcpu_count": 1, "mem_size_mib": 128}}
J
done
printf '#!/bin/busybox sh\n/bin/busybox reboot -f\n' > "$work/init"; chmod +x "$work/init"
python3 -I tools/nested/mkcpio.py "$work/quit" bin=@dir dev=@dir dev/console=@node:5:1 bin/busybox="$BUSYBOX" init="$work/init"
sed 's#/guest/initrd#/guest/quit#; s/: 128/: 256/' "$work/Image.json" > "$work/quit.json"
echo "runs=$runs" > "$work/script"
cat >> "$work/script" <<'S'
b="bloodvm --no-api --config-file"; f="firecracker --no-api --config-file"
launch 5 $b /guest/tiny.json > /dev/null; launch 5 $f /guest/tiny.json > /dev/null
for round in 1 2 3 4 5; do
  echo "start bloodvm     $(launch $runs $b /guest/tiny.json)"
  echo "start firecracker $(launch $runs $f /guest/tiny.json)"
done
for round in 1 2 3; do
  for v in bloodvm firecracker; do echo "instance-start $v $(instance $v /guest/large 40 50000)"; done
  for v in bloodvm firecracker; do echo "launch-to-guest, no pause, $v $(instance $v /guest/large 30 0 total)"; done
done
boot() {
  read -r t0 _ < /proc/uptime; for i in 1 2 3 4 5 6 7 8; do $2 /guest/quit.json < /dev/null > /tmp/o 2>&1 || echo "error: $1 ended with $?"; done; read -r t1 _ < /proc/uptime
  echo "boot and reboot $1 mean of 8: $(awk "BEGIN{print int(($t1 - $t0) * 1000 / 8)}") ms"
}
for round in 1 2 3 4 5; do boot bloodvm "$b"; boot firecracker "$f"; done
# Private memory is what one more VM costs; the program's code is shared. Linux
# gives some processes a whole 2 MiB page they hardly use, so one VM says little.
memory() {
  for i in 1 2 3 4 5 6 7 8 9 10; do $2 /guest/Image.json < /dev/null > /tmp/o$i 2>&1 & done; sleep 4
  echo "memory $1 $(grep -l Welcome /tmp/o* | wc -l) of 10 booted"
  # Guest RAM is the only thing of 100 MB or more. Advice about huge pages splits
  # it into mappings side by side that start and end at 2 MiB.
  for p in $(pidof $1); do awk '
    BEGIN { even = "[02468ace]00000$" }
    function end() { all += a; if (size < 100000) { own += a; huge += h; share += m }; size = 0; a = 0; h = 0; m = 0 }
    /^[0-9a-f]+-[0-9a-f]+ /{split($1, at, "-"); whole = at[1] ~ even && at[2] ~ even; if (!whole || at[1] != last) end(); last = whole ? at[2] : ""}
    /^Size:/{size+=$2} /^Pss:/{m+=$2} /^Anonymous:/{a+=$2} /^AnonHugePages:/{h+=$2}
    END{end(); print own+0, huge+0, share+0, all+0}' /proc/$p/smaps; done | sort -n |
    awk -v n=$1 '{l=l" "$1; if($2)k++; t+=$1; m+=$3; g+=$4} END{print "memory", n, "private kB:" l ", mean", int(t/NR) ", with its share of the code", int(m/NR) ", " k+0, "of", NR, "have a huge page; with the guest", int(g/NR)}'
  kill -9 $(pidof $1); wait 2> /dev/null
}
for round in 1 2 3; do memory bloodvm "$b"; memory firecracker "$f"; done
S
L1_MIB=4096 tools/nested/run.sh "$work/script" 200 bin/launch="$work/launch" bin/instance="$work/instance" guest/large="$work/large" guest/quit="$work/quit" guest/quit.json="$work/quit.json" guest/tiny="$work/tiny" guest/tiny.json="$work/tiny.json" guest/Image.json="$work/Image.json" 2>&1 | grep -aE '^(start|instance|launch|boot|memory)|rror|not found'
