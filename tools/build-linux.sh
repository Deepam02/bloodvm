#!/bin/sh
# Cross-builds .build/<program>-<arch> from macOS as static musl binaries.
# Usage: [PROGRAMS="bloodvm ..."] tools/build-linux.sh aarch64|x86_64 [blood build flags]
set -eu
cd "$(dirname -- "$0")/.."
arch=$1; shift
root=$PWD
mkdir -p .build
[ -f ".build/musl-$arch/usr/include/$arch-linux-musl/stdlib.h" ] || tools/cross/sysroot.sh "$arch"
for program in ${PROGRAMS:-bloodvm seccompiler jailer}; do
  BLOOD_MUSL_SYSROOT="$root/.build/musl-$arch" BLOOD_CC="$root/tools/cross/clang" \
    blood build "$program.main" --target "$arch-unknown-linux-musl" -o ".build/$program-$arch" "$@" 2>&1 |
    grep -v 'unable to open library directory'
done
