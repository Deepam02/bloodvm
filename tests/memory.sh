#!/bin/sh
# Checks what becomes of guest memory that is given back, supplied by another
# process or shared with one, which may also serve a disk, on Linux in the
# nested host.
# Usage: tests/memory.sh [STEP...], as named in tests/memory-steps.sh; all by default.
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir proc=@dir sys=@dir tmp=@dir \
  dev/console=@node:5:1 bin/busybox="$BUSYBOX" init=tests/guest/told
for tool in uffd_handler vhost_blk pages; do tools/cross/clang --target=$ARCH-linux-musl -static -O1 tests/$tool.c -o "$work/$tool"; done
{ echo "steps='$*'"; cat tests/memory-steps.sh; } > "$work/script"
L1_MIB=3072 tools/nested/run.sh "$work/script" 250 guest/test-initrd="$work/initrd" bin/uffd_handler="$work/uffd_handler" bin/vhost_blk="$work/vhost_blk" bin/pages="$work/pages" \
  bin/probe=.build/probe-$ARCH > "$work/out"
cat "$work/out"
grep -q '^finished' "$work/out" && ! grep -q 'not ok' "$work/out" && echo PASS || { echo FAIL; exit 1; }
