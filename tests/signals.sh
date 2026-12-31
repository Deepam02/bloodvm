#!/bin/sh
# Sends BloodVM and Firecracker the signals that end them, and compares the exit
# codes, the log, and the last line of metrics. Both run a guest, under their
# filters, on Linux/KVM in a nested host. Also loses metrics to a full disk.
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cat > "$work/script" <<'S'
expect() { name=$1; shift; if "$@"; then echo "ok $name"; else echo "not ok $name"; fi; }
same() { if cmp -s "$2" "$3"; then echo "ok $1"; else echo "not ok $1"; diff "$3" "$2" | sed 's/^/  /'; fi; }
rm -f /tmp/v.sock
cat > /tmp/vm.json <<J
{"boot-source": {"kernel_image_path": "/guest/Image", "initrd_path": "/guest/initrd", "boot_args": "console=ttyS0 reboot=k panic=1 quiet i8042.dumbkbd rdinit=/bin/sleep -- 60"},
 "drives": [], "machine-config": {"vcpu_count": 1, "mem_size_mib": 128}, "vsock": {"guest_cid": 3, "uds_path": "/tmp/v.sock"}}
J
# A field of the last metrics line, and how many lines there are.
field() { tail -1 /tmp/$1.metrics | grep -o "\"$2\":[0-9]*" | head -1; }
start() {
  rm -f /tmp/sock /tmp/v.sock /tmp/$1.log /tmp/$1.metrics; : > /tmp/$1.log; : > /tmp/$1.metrics
  $1 --api-sock /tmp/sock --config-file /tmp/vm.json --log-path /tmp/$1.log --metrics-path "${metrics:-/tmp/$1.metrics}" --show-level < /dev/null > /tmp/$1.out 2>&1 & pid=$!
  for _ in $(seq 40); do [ -S /tmp/sock ] && break; usleep 50000; done; usleep 300000
}
for signal in HUP:sighup ILL:sigill BUS:sigbus SEGV:sigsegv XCPU:sigxcpu XFSZ:sigxfsz SYS:num_faults; do
  for v in bloodvm firecracker; do
    start $v; began=$(date +%s); kill -${signal%:*} $pid; wait $pid; code=$?
    { echo "exit code $code"
      sed -E 's/^[0-9T:.-]+ \[/[/' /tmp/$v.log | grep 'Shutting\|write metrics'
      echo "$(wc -l < /tmp/$v.metrics) lines of metrics, the last with $(field $v ${signal#*:}) $(field $v panic_count)"; } > /tmp/$v.said
    [ $(($(date +%s) - began)) -lt 2 ] || echo "not ok $v-took-long"
  done
  same "signal-${signal%:*}" /tmp/bloodvm.said /tmp/firecracker.said
done
sed 's/^/SYS: /' /tmp/bloodvm.said

# A signal to a vCPU thread, which has another filter.
for v in bloodvm firecracker; do
  start $v
  for t in /proc/$pid/task/*; do [ "$(basename $t)" != $pid ] && [ "$(cut -d' ' -f14 $t/stat)" -ge 0 ] && grep -q "vcpu\|bloodvm" $t/comm && last=$(basename $t); done
  kill -SEGV $last; wait $pid; echo "exit code $?" > /tmp/$v.said
done
same signal-to-a-thread /tmp/bloodvm.said /tmp/firecracker.said
expect thread-named grep -q ':fc_vcpu:ERROR] Shutting down' /tmp/bloodvm.log

# A signal while the monitor waits for its first request.
for v in bloodvm firecracker; do
  rm -f /tmp/sock; $v --api-sock /tmp/sock < /dev/null > /tmp/$v.out 2>&1 & pid=$!
  usleep 300000; kill -HUP $pid; wait $pid; { echo "exit code $?"; grep -o 'Shutting.*' /tmp/$v.out; } > /tmp/$v.said
done
same signal-before-the-guest /tmp/bloodvm.said /tmp/firecracker.said

# Metrics nobody can store.
. /guest/api-client; sock=/tmp/sock metrics=/dev/full
for v in bloodvm firecracker; do
  start $v
  { req PUT /actions '{"action_type": "FlushMetrics"}' | sed '/^Content-Length/d'; sed -E 's/^[0-9T:.-]+ \[/[/; s/:fc_api:/:main:/' /tmp/$v.log | grep 'write metrics'
  kill -HUP $pid; wait $pid; echo "exit code $?"
  sed -E 's/^[0-9T:.-]+ \[/[/' /tmp/$v.log | grep 'while stopping'; } > /tmp/$v.said
done
same full-disk /tmp/bloodvm.said /tmp/firecracker.said
sed 's/^/full disk: /' /tmp/bloodvm.said

# A client that leaves too early doesn't end the monitor, which counts it.
metrics=
for v in bloodvm firecracker; do
  start $v; kill -PIPE $pid; usleep 50000; kill -PIPE $pid; usleep 50000
  req PUT /actions '{"action_type": "FlushMetrics"}' | sed '/^Content-Length/d' > /tmp/$v.said
  field $v sigpipe >> /tmp/$v.said
  kill -HUP $pid; wait $pid
done
same lost-clients /tmp/bloodvm.said /tmp/firecracker.said
expect lost-clients-counted grep -q '"sigpipe":2' /tmp/bloodvm.said
echo finished
S
tools/nested/run.sh "$work/script" 100 guest/api-client=tests/guest/api-client > "$work/out"
grep -aE '^(ok|not ok|finished|SYS|full|  )' "$work/out" || true
grep -q '^finished' "$work/out" && ! grep -q '^not ok' "$work/out" && echo PASS || { echo FAIL; exit 1; }
