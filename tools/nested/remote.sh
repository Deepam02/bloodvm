# Runs on the machine LINUX_HOST names. `run SECONDS` unpacks the archive on its
# standard input and starts its init. Everything mounted or started there is gone
# when that ends.
run() {
  root=; [ "$(id -u)" = 0 ] || root=sudo
  for m in tun loop; do $root modprobe $m 2> /dev/null; done
  # Without this, a run that takes too long would leave its programs behind.
  kill=; unshare --help 2>&1 | grep -q kill-child && kill=--kill-child
  dir=$(mktemp -d) && cd "$dir" || exit
  gunzip | $root cpio -idm 2> /dev/null
  $root timeout "$1" unshare -m -p -n -f $kill chroot "$dir" /bin/busybox env IN_CHROOT=1 /bin/busybox sh /init < /dev/null 2>&1
  cd / && $root rm -rf "$dir"
}
