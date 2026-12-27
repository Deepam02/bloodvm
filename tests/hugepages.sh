#!/bin/sh
# Runs guests in each kind of host page under BloodVM and under Firecracker in
# a nested host, and looks from the host at which pages they got.
set -eu
cd "$(dirname -- "$0")/.."
. tools/arch.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cat > "$work/init" <<'I'
#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc none /proc; mount -t devtmpfs none /dev 2>/dev/null
now() { awk '{ print $1 * 1000 }' /proc/uptime; }
start=$(now)
dd if=/dev/zero of=/tmp/fill bs=1M count=100 2>/dev/null
echo "filled 100 MiB in $(($(now) - start)) ms"
sum=$(md5sum < /tmp/fill); rm /tmp/fill
[ "$sum" = "2f282b84e7e608d5852449ed940bfc51  -" ] && echo "ok fill" || echo "not ok fill"
sleep 2
reboot -f
I
python3 -I tools/nested/mkcpio.py "$work/initrd" bin=@dir dev=@dir proc=@dir tmp=@dir \
  dev/console=@node:5:1 bin/busybox="$BUSYBOX" init="$work/init"
for pages in None Transparent 2M; do
  cat > "$work/$pages.json" <<J
{"boot-source": {"kernel_image_path": "/guest/Image", "initrd_path": "/guest/test-initrd", "boot_args": "console=ttyS0 reboot=k panic=1 i8042.dumbkbd quiet"},
 "drives": [], "machine-config": {"vcpu_count": 1, "mem_size_mib": 256, "huge_pages": "$pages"},
 "balloon": {"amount_mib": 0, "deflate_on_oom": false, "free_page_reporting": true}, "memory-hotplug": {"total_size_mib": 256}}
J
done
cat > "$work/script" <<'S'
free() { awk '/^HugePages_Free/ { print $2 }' /proc/meminfo; }
echo madvise > /sys/kernel/mm/transparent_hugepage/enabled
run() {
  before=$(free)
  timeout 15 $1 --no-api --config-file /guest/$2.json < /dev/null > /tmp/out 2>&1 & sleep 1.5
  # The one mapping as large as the guest's memory.
  kib=$(awk '/^Size:/ { big = $2 == 262144 } big && /^(AnonHugePages|Private_Hugetlb):/ { n += $2 } END { print n + 0 }' /proc/$(pidof $1)/smaps)
  wait
  # The kernel may still be freeing them.
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ "$(free)" = "$before" ] && break; usleep 100000; done
  [ "$(free)" = "$before" ] || echo "not ok pages-returned"
  tr -d '\r' < /tmp/out | grep -aE '^(ok|not ok|filled) |rror|anic'
  echo "huge pages behind the guest: $((kib / 1024)) MiB"
  case $2 in None) [ $kib = 0 ];; *) [ $kib -ge 102400 ];; esac && echo "ok kind-of-page" || echo "not ok kind-of-page"
}
for round in 1 2; do for pages in None Transparent 2M; do for vmm in bloodvm firecracker; do
  # A host that has been up for a while needs room made for huge pages.
  echo 3 > /proc/sys/vm/drop_caches; echo 1 > /proc/sys/vm/compact_memory
  # Enough for the guest, but not for its hotpluggable memory, too.
  [ $pages = 2M ] && echo 140 > /proc/sys/vm/nr_hugepages || echo 0 > /proc/sys/vm/nr_hugepages
  run $vmm $pages | sed "s/^/[$vmm $pages] /"
done; done; done
echo 100 > /proc/sys/vm/nr_hugepages
timeout 5 bloodvm --no-api --config-file /guest/2M.json < /dev/null 2>&1 | grep Error | sed 's/^/[too few] /'
S
tools/nested/run.sh "$work/script" 90 guest/test-initrd="$work/initrd" guest/None.json="$work/None.json" guest/Transparent.json="$work/Transparent.json" \
  guest/2M.json="$work/2M.json" > "$work/out"
grep -aE '^\[(blood|fire|too)' "$work/out" || cat "$work/out"
[ "$(grep -ac '^\[.*\] ok' "$work/out")" = 24 ] && ! grep -aqE '^\[(blood|fire).*(not ok|rror|anic)' "$work/out" && grep -aq 'too few.*too few free huge pages' "$work/out" && echo PASS || { echo FAIL; exit 1; }
