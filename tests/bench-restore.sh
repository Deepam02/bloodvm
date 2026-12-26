#!/bin/sh
# Compares BloodVM's snapshot restore with Firecracker's on nested Linux/KVM:
# the time from PUT /snapshot/load until the restored guest prints, for a bare
# loop and for Linux with a shell, at 128 and 512 MiB. The memory files are in
# the page cache. Usage: tests/bench-restore.sh [RUNS]
set -eu
cd "$(dirname -- "$0")/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 -I tests/tiny_kernel.py "$work/loop" forever
tools/cross/clang --target=aarch64-linux-musl -static -O2 -s tests/restore.c -o "$work/restore"
cat > "$work/init" <<'S'
#!/bin/busybox sh
while :; do printf '\001'; done
S
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir dev/console=@node:5:1 bin/busybox=.assets/nested/bb/bin/busybox.static init="$work/init"
cat > "$work/script" <<S
runs=${1:-30} monitors="${MONITORS:-bloodvm firecracker}"
S
cat >> "$work/script" <<'S'
for mib in 128 512; do
  echo "a bare loop"
  restore $runs $mib '{"kernel_image_path":"/guest/loop","boot_args":"console=ttyS0"}' 5 $monitors
  echo "Linux with a shell"
  restore $runs $mib '{"kernel_image_path":"/guest/Image","initrd_path":"/guest/shell","boot_args":"console=ttyS0 quiet reboot=k panic=1"}' 5 $monitors
done
S
L1_MIB=3072 tools/nested/run.sh "$work/script" 58 bin/restore="$work/restore" guest/loop="$work/loop" guest/shell="$work/initrd" 2>&1 | grep -aE '^(restore|a bare|Linux with)|rror|not found|panic|Killed|stopped'
