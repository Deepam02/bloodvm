#!/bin/sh
# Boots a real guest on this machine's hypervisor and checks it from inside.
# Needs .build/bloodvm (tools/build-mac.sh) and the downloads in .assets.
set -eu
cd "$(dirname -- "$0")/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir proc=@dir sys=@dir tmp=@dir \
  dev/console=@node:5:1 bin/busybox=.assets/nested/bb/bin/busybox.static init=tests/guest/init
fail=0
for cpus in 1 4; do
  python3 -I tests/config.py "$work" "$PWD/.assets/guest/vmlinux-6.1.188" "$work/initrd" $cpus > "$work/vm.json"
  ( .build/bloodvm --config-file "$work/vm.json" < /dev/null > "$work/log" 2>&1 & vm=$!
    ( sleep 15; kill $vm ) > /dev/null 2>&1 & timer=$!
    wait $vm || true; kill $timer 2>/dev/null ) 2>/dev/null || true
  tr -d '\r' < "$work/log" | grep -aE '^(ok|not ok) |^bloodvm' | sed "s/^/[$cpus vcpu] /"
  grep -aq 'guest done' "$work/log" && ! grep -aq '^not ok' "$work/log" || { fail=1; tail -20 "$work/log"; }
done
[ $fail = 0 ] && echo PASS || { echo FAIL; exit 1; }
