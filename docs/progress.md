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
| Snapshots | verified on a branch, not merged |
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
| Vsock, small connections | | | about 2x slower |

A bare C program that makes only the KVM calls every monitor needs takes 0.9 ms from launch to the first guest instruction, so no monitor can be much faster than 1.4 ms at that on this machine.

## Checks

| Check | Command |
| --- | --- |
| Unit tests | `blood test vmm`, `blood test host` |
| Guest on this Mac | `tests/boot.sh` |
| API and staging on this Mac | `tests/api.sh`, `tests/staging.sh` |
| On nested KVM next to Firecracker | `tests/kvm.sh`, `tests/net.sh`, `tests/parity.sh`, `tests/mmds.sh`, `tests/hugepages.sh`, `tests/jailer.sh`, `tests/seccomp.sh` |

## Outstanding

- Merge snapshots, then the missing rows above. Snapshots must also save the metadata service's version, address and interfaces.
- Metrics count frames and bytes per interface, but not queue events, missing buffers or the latency of tap writes.
- A configuration file is refused in the words of a bad request, not in Firecracker's.
- Serial output has no rate limit. What a stalled reader leaves no room for is lost, as in Firecracker.
- One run on bare-metal Linux before any published claim.
