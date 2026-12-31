# Names the files the Linux tests need for ARCH (aarch64 unless set). Source it
# from the repository's root.
ARCH=${ARCH:-aarch64}
if [ "$ARCH" = aarch64 ]; then
  BUSYBOX=.assets/nested/bb/bin/busybox.static FIRECRACKER=.assets/firecracker
  KERNEL=.assets/guest/vmlinux-6.1.188 INITRD=.assets/guest/initramfs.cpio
else
  BUSYBOX=.assets/$ARCH/busybox FIRECRACKER=.assets/$ARCH/firecracker
  KERNEL=.assets/$ARCH/vmlinux INITRD=.assets/$ARCH/initramfs.cpio
fi

# PCI=1 starts every monitor under test with --enable-pci. Interrupt messages
# get lost in the nested host on a Mac unless it traps the guest's accesses to
# the interrupt controller, under Firecracker too.
if [ -n "${PCI:-}" ] && [ "$ARCH" = aarch64 ]; then export L1_ARGS="${L1_ARGS:-} kvm-arm.vgic_v3_group1_trap=1"; fi
# right_bus FILE: whether the guests under BloodVM, whose output is in FILE,
# found their devices behind PCI or not as PCI says.
right_bus() { on=; ! grep 'ok on-pci-bus' "$1" | grep -qv firecracker || on=1; [ "$on" = "${PCI:+1}" ]; }

# module NAME FILE: a module for the nested host's kernel. A machine of its own
# has them, so FILE is empty then.
module() {
  if [ -n "${LINUX_HOST:-}" ]; then : > "$2"; else gunzip -c .assets/nested/linux/lib/modules/*/kernel/"$1".ko.gz > "$2"; fi
}
