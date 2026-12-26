# Progress

Status words: **verified** (a test ran and passed), **built** (compiles, not exercised), **missing**.

## Where it runs

| Host | Status |
| --- | --- |
| macOS, Apple silicon, Hypervisor.framework | verified |
| Linux arm64, KVM, nested inside the above | verified |
| Linux arm64, KVM, bare metal | not tested: no such machine |
| Linux x86_64, KVM | built; tables and CPUID checked by unit tests, never booted. Startup code read against the KVM interface |

## Parity with Firecracker 1.19

| Area | Status |
| --- | --- |
| Block (virtio-mmio, Sync engine), entropy, serial, RTC, power button | verified |
| Network and rate limiters | verified on Linux |
| Vsock | verified |
| Balloon, pmem, memory hotplug | verified, with resizing, statistics and hinting through the API |
| API, logger, metrics | verified: 17 of 312 test requests are answered differently, see `tests/parity.expected` |
| Jailer, seccomp filters | verified. A filter file is JSON from our `seccompiler`, not Firecracker's format |
| Metadata service (MMDS) | verified on Linux: V1 and V2 answer a guest as Firecracker does. The Mac has no network to reach it by |
| Huge pages (`2M`, `Transparent`) | verified on Linux |
| Snapshots: `Full` and `Diff`, all devices, overrides, memory from a file | verified on arm64, on both hypervisors |
| Snapshots: memory from a page fault handler (`Uffd`) | built: the test host's kernel has no userfaultfd |
| Snapshots on x86-64, with `--nested`, onto huge pages or `SharedMemfd` | missing, refused |
| PCI, CPU templates, vhost-user, Async I/O engine, GDB | missing |

## Benchmarks

Against the official Firecracker 1.19.0 binary, on 2026-12-26 with nothing else running. Both run in the same Linux guest, **nested on an M5 MacBook Air**, with seccomp on and taking turns. Bare-metal numbers will differ. Where a range is given, it is that of the rounds' medians. The raw output is in `docs/results`.

### Startup and restore

`tests/bench.sh 30` and `tests/bench-restore.sh 30`.

| Measure | BloodVM | Firecracker | |
| --- | --- | --- | --- |
| `InstanceStart` to first guest instruction, configured 50 ms before, 36 MB kernel | 0.75-1.1 ms | 14-18 ms | 12-22x faster |
| The same without a pause, from launching the monitor | 3.8-5.8 ms | 4.1-4.5 ms | level; BloodVM's p95 is worse, 10-11 ms against 5-8 ms |
| Launch to first guest instruction, config file, 4 KB kernel | 0.8-1.9 ms | 0.8-1.9 ms | level |
| `PUT /snapshot/load` to the first byte of a restored bare loop, 128 MiB | 1.1 ms | 1.5 ms | 1.4x faster |
| The same, 512 MiB | 1.2 ms | 2.1 ms | 1.8x faster, varies |
| The same, Linux printing from a shell, 128 MiB | 14.6 ms | 15.2 ms | level |
| The same, 512 MiB | 14.6 ms | 14.9 ms | level |

The first row is not work saved but work done earlier: BloodVM builds the VM while the API is quiet. It helps whoever configures a VM ahead of its start, and nobody else.

### Memory

Private memory of each of ten monitors beside idle 128 MiB guests, six rounds. What one more VM costs is this and its guest's memory; the program's code, 2.1 MB for BloodVM, is shared.

| | BloodVM | Firecracker |
| --- | --- | --- |
| Without a stray huge page | 272 kB | 164 kB |
| With one | 2.3 MB | 2.2 MB |
| Processes that got one, where Linux hands them out freely (`transparent_hugepage/enabled` is `always`) | 9 of 60, between 0 and 7 of 10 per round | 52 of 60 |

So BloodVM takes less on average on such a host, and more where huge pages must be asked for (`madvise`).

A bare C program that makes only the KVM calls every monitor needs takes 0.9 ms from launch to the first guest instruction, so no monitor can be much faster than 1.4 ms at that on this machine.

A restored Linux takes some 400 page faults before it prints, and nested KVM makes each one slow, so neither monitor controls that time.

### Device I/O

`tests/bench-io.sh 5`: medians of five boots each. Disk requests are `O_DIRECT` in the guest and hit the host's page cache.

| Measure | BloodVM | Firecracker | |
| --- | --- | --- | --- |
| Read 4 KiB, one at a time | 108 us | 171 us | 1.6x faster |
| Write 4 KiB, one at a time | 109 us | 172 us | 1.6x faster |
| Read 4 KiB, 32 at a time | 170,000/s | 106,000/s | 1.6x faster |
| Write 4 KiB, 32 at a time | 171,000/s | 107,000/s | 1.6x faster |
| Read 1 MiB into contiguous memory | 139 us | 207 us | 1.5x faster |
| Read 1 MiB into scattered pages | 258 us | 1464 us | 5.7x faster |
| Vsock, first round trip on a connection | 420 us | 441 us | level |
| Vsock round trip | 151 us | 206 us | 1.4x faster |
| Vsock connection from the guest | 213 us | 385 us | 1.8x faster |
| Vsock connection from the host | 302 us | 457 us | 1.5x faster |
| Ping | 105 us | 171 us | 1.6x faster |
| Smallest frames sent | 1,820,000/s | 298,000/s | 6.1x faster |
| Smallest frames received | 1,860,000/s | 1,500,000/s | 1.2x faster |
| Load of a device register | under 0.1 us | 41 us | no exit |
| Store to a device register | 45 us | 41 us | 0.9x: slower |
| An exit the kernel handles | 21 us | 21 us | level: the same kernel code |

An exit costs far more nested than on bare metal, and most of these gains come from fewer exits, so expect smaller ones there. Firecracker's PCI transport, not measured here, also avoids the register accesses.

## Checks

| Check | Command |
| --- | --- |
| Unit tests | `blood test vmm`, `blood test host` |
| Guest on this Mac | `tests/boot.sh`, `tests/bare.sh` |
| API and staging on this Mac | `tests/api.sh`, `tests/staging.sh` |
| Benchmarks next to Firecracker | `tests/bench.sh`, `tests/bench-restore.sh`, `tests/bench-io.sh` |
| Snapshots on this Mac, and on nested KVM | `tests/snapshot.sh`, `tests/snapshot.sh kvm` |
| On nested KVM next to Firecracker | `tests/kvm.sh`, `tests/net.sh`, `tests/parity.sh`, `tests/mmds.sh`, `tests/hugepages.sh`, `tests/jailer.sh`, `tests/seccomp.sh` |

The nested suites and benchmarks also run on any Linux machine with KVM that you reach by SSH. There they need root or `sudo`, `cpio` and `unshare`:

```sh
tools/fetch-x86.sh          # once: some 60 MB into .assets/x86_64
PROGRAMS="bloodvm seccompiler jailer probe" tools/build-linux.sh x86_64
ARCH=x86_64 LINUX_HOST="ssh root@machine" tests/kvm.sh
```

This path was tested with the nested arm64 host standing in for the machine. No x86-64 machine has run it yet. `tests/hugepages.sh` reserves huge pages on the machine, and `tests/snapshot.sh kvm` can't pass on x86-64 until snapshots work there.

## Outstanding

- The missing rows above.
- Metrics count frames and bytes per interface, but not queue events, missing buffers or the latency of tap writes.
- A configuration file is refused in the words of a bad request, not in Firecracker's.
- Serial output has no rate limit. What a stalled reader leaves no room for is lost, as in Firecracker.
- One run on bare-metal Linux before any published claim.
