#!/bin/sh
# Cross-builds .build/bloodvm-<arch> from macOS as a static musl binary.
# Usage: tools/build-linux.sh aarch64|x86_64 [blood build flags]
set -eu
cd "$(dirname -- "$0")/.."
arch=$1; shift
root=$PWD
mkdir -p .build
[ -f ".toolchain/musl-$arch/usr/lib/$arch-linux-musl/libc.a" ] || tools/cross/sysroot.sh "$arch"
BLOOD_MUSL_SYSROOT="$root/.toolchain/musl-$arch" BLOOD_CC="$root/tools/cross/clang" \
  blood build bloodvm.main --target "$arch-unknown-linux-musl" -o ".build/bloodvm-$arch" "$@" 2>&1 |
  grep -v 'unable to open library directory'
