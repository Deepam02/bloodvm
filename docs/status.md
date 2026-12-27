# Status

Status words: **verified** (a test ran and passed), **built** (compiles, not exercised), **missing**.

## Where it runs

| Host | Status |
| --- | --- |
| macOS, Apple silicon, Hypervisor.framework | verified |
| Linux arm64, KVM, nested inside the above | verified |
| Linux arm64, KVM, bare metal | not tested: no such machine |
| Linux x86_64, KVM, AMD, in a virtual machine | verified |
| Linux x86_64, KVM, Intel or bare metal | not tested: no such machine |

## Parity with Firecracker 1.19

| Area | Status |
| --- | --- |
| Block (virtio-mmio, Sync engine), entropy, serial, RTC and power button (arm64), keyboard controller (x86-64) | verified |
| Network and rate limiters | verified on Linux |
| Vsock | verified |
| Balloon, pmem, memory hotplug | verified, with resizing, statistics and hinting through the API |
| API, logger, metrics | verified: 17 of 312 test requests are answered differently, see `tests/parity.expected` |
| Jailer, seccomp filters | verified. A filter file is JSON from our `seccompiler`, not Firecracker's format |
| Metadata service (MMDS) | verified on Linux: V1 and V2 answer a guest as Firecracker does. The Mac has no network to reach it by |
| Huge pages (`2M`, `Transparent`) | verified on Linux |
| Snapshots: `Full` and `Diff`, all devices, overrides, memory from a file | verified on arm64, on both hypervisors, and on x86-64 |
| Snapshots: `Full` ones leave out empty memory, and leave a clone's own memory file sparse | verified on arm64, on both hypervisors |
| Snapshots: empty memory is restored as huge pages | verified on KVM, arm64 and x86-64 |
| Snapshots: copying memory while the VM runs (`PUT /snapshot/prepare`), which Firecracker doesn't have | verified on KVM, arm64 and x86-64; refused on macOS and without `track_dirty_pages` |
| Snapshots: working sets, which Firecracker doesn't have | verified on KVM, arm64 and x86-64, also a list used in a jail, where recording one is refused |
| Snapshots: memory from a page fault handler (`Uffd`) | verified on x86-64; built on arm64, where the test host's kernel has no userfaultfd |
| Snapshots: `clock_realtime` | verified on x86-64, where it goes by the hosts' wall clocks, unlike in Firecracker: see `docs/architecture.md`; refused on arm64, as in Firecracker |
| Snapshots: loading on another x86-64 host than the one that took them, AMX, shadow stacks, scaling the TSC | built: there is one test machine, and its KVM offers guests neither AMX nor shadow stacks |
| Snapshots with `--nested`, onto huge pages or `SharedMemfd` | missing, refused |
| PCI, CPU templates, vhost-user, Async I/O engine, GDB | missing |

## Checks

| Check | Command |
| --- | --- |
| Unit tests | `blood test vmm`, `blood test host` |
| Guest on this Mac | `tests/boot.sh`, `tests/bare.sh` |
| API and staging on this Mac | `tests/api.sh`, `tests/staging.sh` |
| Benchmarks next to Firecracker | `tests/bench.sh`, `tests/bench-restore.sh`, `tests/bench-io.sh` |
| Snapshots on this Mac, and on KVM | `tests/snapshot.sh`, `tests/snapshot.sh kvm` |
| Snapshots of a busy guest, on KVM next to Firecracker | `tests/live.sh` |
| On nested KVM next to Firecracker | `tests/kvm.sh`, `tests/net.sh`, `tests/parity.sh`, `tests/mmds.sh`, `tests/hugepages.sh`, `tests/jailer.sh`, `tests/seccomp.sh` |

The nested suites and benchmarks also run on any Linux machine with KVM that you reach by SSH. There they need root or `sudo`, `tar` and `unshare`:

```sh
tools/fetch-x86.sh          # once: some 60 MB into .assets/x86_64
PROGRAMS="bloodvm seccompiler jailer probe" tools/build-linux.sh x86_64
ARCH=x86_64 LINUX_HOST="ssh root@machine" tests/kvm.sh
```

`tests/hugepages.sh` reserves huge pages on that machine. On x86-64 `tests/snapshot.sh kvm` also restores a guest of 3.5 GiB, which takes 8 GB of memory and 7 GB of disk there.

## Outstanding

- The missing rows above.
- Metrics count frames and bytes per interface, but not queue events, missing buffers or the latency of tap writes.
- A configuration file is refused in the words of a bad request, not in Firecracker's.
- Serial output has no rate limit. What a stalled reader leaves no room for is lost, as in Firecracker.
- One run on bare-metal Linux before any published claim.
