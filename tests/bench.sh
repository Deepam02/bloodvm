#!/bin/sh
# Compares BloodVM's own costs with Firecracker's on nested Linux/KVM:
# the time from launch until the guest's first instructions have printed a byte,
# the time from InstanceStart until then when the VM was configured 50 ms before,
# and the monitor's memory beside a booted, idle guest. Default security filters are on
# in both. Usage: tests/bench.sh [RUNS]
set -eu
cd "$(dirname -- "$0")/.."
runs=${1:-60}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 -I tests/tiny_kernel.py "$work/tiny"
for p in launch instance; do tools/cross/clang --target=aarch64-linux-musl -static -O2 -s tests/$p.c -o "$work/$p"; done
# As large as a real kernel, so that loading it costs the same.
python3 -I -c 'import os, sys; k = open(sys.argv[1], "rb").read(); open(sys.argv[2], "wb").write(k + os.urandom((36 << 20) - len(k)))' "$work/tiny" "$work/large"
for k in tiny Image; do cat > "$work/$k.json" <<J
{"boot-source": {"kernel_image_path": "/guest/$k", $([ $k = tiny ] || echo '"initrd_path": "/guest/initrd",') "boot_args": "console=ttyS0 reboot=k panic=1 quiet"},
 "drives": [], "machine-config": {"vcpu_count": 1, "mem_size_mib": 128}}
J
done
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
memory() {
  $2 /guest/Image.json < /dev/null > /tmp/o 2>&1 & sleep 1.5
  p=$(pidof "$3")
  # Guest RAM is the only mapping of 100 MB or more.
  awk -v n="$1" '/^Size:/{big=$2>=100000} /^Pss:/{if(big)g+=$2;else m+=$2} /^Private_Dirty:/{if(!big)d+=$2} END{print "memory", n, m, "kB monitor (private dirty", d, "kB), guest", g, "kB"}' /proc/$p/smaps
  grep -c Welcome /tmp/o | sed "s/^/booted $1 /"
  kill -9 $p; wait 2> /dev/null
}
for round in 1 2 3; do memory bloodvm "$b" bloodvm; memory firecracker "$f" firecracker; done
S
tools/nested/run.sh "$work/script" 60 bin/launch="$work/launch" bin/instance="$work/instance" guest/large="$work/large" guest/tiny="$work/tiny" guest/tiny.json="$work/tiny.json" guest/Image.json="$work/Image.json" 2>&1 | grep -aE '^(start|instance|launch|memory|booted)|rror|not found'
