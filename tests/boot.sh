#!/bin/sh
# Boots a real guest on this machine's hypervisor and checks it from inside.
# Needs .build/bloodvm (tools/build-mac.sh) and the downloads in .assets.
set -eu
cd "$(dirname -- "$0")/.."
tests/guest/build-vsock.sh
work=$(mktemp -d); trap 'kill $echo; wait $echo 2>/dev/null || true; rm -rf "$work"' EXIT
.build/vsock-host serve "$work/v.sock_52" & echo=$!
# macOS takes its time over the first run of a new binary.
until [ -S "$work/v.sock_52" ]; do sleep 0.01; done
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir proc=@dir sys=@dir tmp=@dir \
  dev/console=@node:5:1 bin/busybox=.assets/nested/bb/bin/busybox.static init=tests/guest/init \
  bin/vsock=.build/vsock-guest
fail=0
for cpus in 1 4; do
  python3 -I tests/config.py "$work" "$PWD/.assets/guest/vmlinux-6.1.188" "$work/initrd" $cpus > "$work/vm.json"
  rm -f "$work/v.sock"
  ( .build/bloodvm --no-api --config-file "$work/vm.json" < /dev/null > "$work/log" 2>&1 & vm=$!
    ( sleep 15; kill $vm ) > /dev/null 2>&1 & timer=$!
    .build/vsock-host call "$work/v.sock" 1000000 8 70 > "$work/host" 2>&1 && echo "ok vsock-host-side" >> "$work/host" || echo "not ok vsock-host-side" >> "$work/host"
    wait $vm || true; kill $timer 2>/dev/null ) 2>/dev/null || true
  cat "$work/host" >> "$work/log"
  tr -d '\r' < "$work/log" | grep -aE '^(ok|not ok) |^bloodvm' | sed "s/^/[$cpus vcpu] /"
  grep -aq 'guest done' "$work/log" && ! grep -aq '^not ok' "$work/log" || { fail=1; tail -20 "$work/log"; }
done
[ $fail = 0 ] && echo PASS || { echo FAIL; exit 1; }
