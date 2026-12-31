#!/bin/sh
# Compares the CPU templates that have names with Firecracker's, which its sources
# hold as JSON too. Usage: tests/templates.sh FIRECRACKER_CHECKOUT
set -eu
theirs=$(cd "$1/tests/data/custom_cpu_templates" && pwd)
cd "$(dirname -- "$0")/.."
work=$PWD/.build/templates; rm -rf "$work"; mkdir -p "$work"
cp -R vmm tests/x86dump "$work"
sed 's/members: .*/members: ["vmm", "x86dump"]/' workspace.blood > "$work/workspace.blood"
(cd "$work" && blood build x86dump.main -o "$work/dump" < /dev/null)
for name in C3 T2 T2S T2CL T2A V1N1; do
  "$work/dump" template $name > "$work/$name.json"
  printf '%s: ' $name; python3 -I tests/templates.py "$work/$name.json" "$theirs/$name.json"
done
