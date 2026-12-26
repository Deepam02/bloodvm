# Progress

Status words: **verified** (a test ran and passed), **built** (compiles, not exercised), **missing**.

## Where it runs

| Host | Status |
| --- | --- |
| macOS, Apple silicon, Hypervisor.framework | verified |
| Linux arm64, KVM, nested inside the above | verified |
| Linux arm64, KVM, bare metal | not tested: no such machine |
| Linux x86_64, KVM | built; tables and CPUID checked by unit tests, never booted |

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

`tests/bench.sh`, against the official Firecracker 1.19.0 binary. Both run in the same Linux guest, **nested on an M5 MacBook Air**, with seccomp on. Bare-metal numbers will differ. Medians.

| Measure | BloodVM | Firecracker | |
| --- | --- | --- | --- |
| `InstanceStart` to first guest instruction, configured 50 ms before, 36 MB kernel | 1.0-1.1 ms | 19-20 ms | 18x faster |
| The same without a pause, from launching the monitor | 9-11 ms | 11 ms | about level |
| Launch to first guest instruction, config file, 4 KB kernel | 1.6-2.0 ms | 1.4-1.9 ms | slightly slower |
| Monitor memory beside a booted guest, without the API | 1.5 MB, once 3.5 MB | 4.6 MB | 3x less |
| Launch to shutdown of a small Linux guest | 229-259 ms | 240-250 ms | level |
| `PUT /snapshot/load` to the first byte of a restored bare loop, 128 MiB | 0.66-0.76 ms | 0.83-1.04 ms | about 1.3x faster |
| The same, 512 MiB | 0.76-0.94 ms | 0.87-1.33 ms | about 1.3x faster |
| The same, Linux printing from a shell, 128 MiB | 15.8-17.7 ms | 16.6-18.4 ms | about level |
| The same, 512 MiB | 15.5-21.9 ms | 16.4-21.5 ms | about level |

A bare C program that makes only the KVM calls every monitor needs takes 0.9 ms from launch to the first guest instruction, so no monitor can be much faster than 1.4 ms at that on this machine.

The restore rows are from `tests/bench-restore.sh`: three rounds of 40 runs each, the monitors taking turns, on a laptop that was busy with other work. A restored Linux takes some 400 page faults before it prints, and nested KVM makes each one slow, so neither monitor controls that time.

### Device I/O

`tests/bench-io.sh 5` on the same machine: medians of five boots each, alternating, while other work ran. Between runs an hour apart the absolute times halved for both; the ratios are what to compare. Disk requests are `O_DIRECT` in the guest and hit the host's page cache.

| Measure | BloodVM | Firecracker | |
| --- | --- | --- | --- |
| Read 4 KiB, one at a time | 108 us | 174 us | 1.6x faster |
| Write 4 KiB, one at a time | 106 us | 179 us | 1.7x faster |
| Read 4 KiB, 32 at a time | 220,000/s | 105,000/s | 2.1x faster |
| Write 4 KiB, 32 at a time | 267,000/s | 105,000/s | 2.5x faster |
| Read 1 MiB into contiguous memory | 138 us | 203 us | 1.5x faster |
| Read 1 MiB into scattered pages | 277 us | 1500 us | 5.4x faster |
| Vsock, first round trip on a connection | 357 us | 374 us | level |
| Vsock round trip | 177 us | 238 us | 1.3x faster |
| Vsock connection from the guest | 238 us | 399 us | 1.7x faster |
| Vsock connection from the host | 300 us | 463 us | 1.5x faster |
| Ping | 104 us | 175 us | 1.7x faster |
| Smallest frames sent | 1,800,000/s | 284,000/s | 6x faster, varies |
| Smallest frames received | 1,540,000/s | 1,230,000/s | 1.2x faster, varies |
| Load of a device register | under 0.1 us | 42 us | no exit |
| Store to a device register | 50 us | 42 us | 0.86x: slower |
| An exit the kernel handles | 24 us | 22 us | level: the same kernel code |

An exit costs far more nested than on bare metal, and most of these gains come from fewer exits, so expect smaller ones there. Firecracker's PCI transport, not measured here, also avoids the register accesses.

## Checks

| Check | Command |
| --- | --- |
| Unit tests | `blood test vmm`, `blood test host` |
| Guest on this Mac | `tests/boot.sh`, `tests/bare.sh` |
| API and staging on this Mac | `tests/api.sh`, `tests/staging.sh` |
| Device I/O next to Firecracker | `tests/bench-io.sh` |
| Snapshots on this Mac, and on nested KVM | `tests/snapshot.sh`, `tests/snapshot.sh kvm` |
| On nested KVM next to Firecracker | `tests/kvm.sh`, `tests/net.sh`, `tests/parity.sh`, `tests/mmds.sh`, `tests/hugepages.sh`, `tests/jailer.sh`, `tests/seccomp.sh` |

## Outstanding

- The missing rows above.
- Metrics count frames and bytes per interface, but not queue events, missing buffers or the latency of tap writes.
- A configuration file is refused in the words of a bad request, not in Firecracker's.
- Serial output has no rate limit. What a stalled reader leaves no room for is lost, as in Firecracker.
- One run on bare-metal Linux before any published claim.
