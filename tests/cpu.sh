#!/bin/sh
# Compares what a guest can learn of its processor under BloodVM and under
# Firecracker, on Linux with KVM: every CPUID leaf and model-specific register,
# or on arm64 ID registers, caches and the device tree. And how both answer
# requests for CPU templates, and whether a snapshot keeps a template's processor.
# Usage: tests/cpu.sh [TRANSCRIPT]
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
tools/cross/clang --target=$ARCH-linux-musl -static -O2 -s tests/guest/cpu.c -o "$work/init"
python3 -I tools/nested/mkcpio.py "$work/initrd" dev=@dir dev/console=@node:5:1 proc=@dir sys=@dir init="$work/init"
mkdir "$work/cases"; python3 -I tests/cpu.py cases $ARCH "$work/cases"
cat > "$work/script" <<'S'
for vmm in bloodvm firecracker; do echo "--- $vmm"; . /guest/api-client; . /guest/cpu-requests; done
for vm in /guest/case-*.json; do for vmm in bloodvm firecracker; do
  name=${vm#/guest/case-}; echo "=== $vmm ${name%.json}"
  # Both make their output non-blocking, which must not happen to the console.
  timeout 30 $vmm --no-api --config-file $vm < /dev/null 2>&1 | cat
done; done
. /guest/api-client; . /guest/cpu-again
S
set -- "${1:-}"
for vm in "$work"/cases/*.json; do set -- "$@" "guest/${vm##*/}=$vm"; done
to=$1; shift
tools/nested/run.sh "$work/script" 300 guest/api-client=tests/guest/api-client guest/cpu-requests=tests/guest/cpu-requests guest/cpu-again=tests/guest/cpu-again guest/cpu-initrd="$work/initrd" "$@" > "$work/out"
[ -z "$to" ] || cp "$work/out" "$to"
python3 -I tests/cpu.py compare $ARCH "$work/out"
