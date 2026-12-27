# Progress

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
| Snapshots: memory from a page fault handler (`Uffd`) | verified on x86-64; built on arm64, where the test host's kernel has no userfaultfd |
| Snapshots: `clock_realtime` | verified on x86-64, where it goes by the hosts' wall clocks, unlike in Firecracker: see `docs/architecture.md`; refused on arm64, as in Firecracker |
| Snapshots: loading on another x86-64 host than the one that took them, AMX, shadow stacks, scaling the TSC | built: there is one test machine, and its KVM offers guests neither AMX nor shadow stacks |
| Snapshots with `--nested`, onto huge pages or `SharedMemfd` | missing, refused |
| PCI, CPU templates, vhost-user, Async I/O engine, GDB | missing |

## Benchmarks

`tests/compare.sh BLOODVM FIRECRACKER` repeats the most important one on any Linux machine with KVM in half a minute.

### x86-64

Against the official Firecracker 1.19.0 binary on 2026-12-27, in a cloud virtual machine: 4 vCPUs of an AMD EPYC 9355P, 8 GB, Ubuntu 24.04, Linux 7.0. KVM is therefore **nested, and the processor is shared** with other customers, so times vary from round to round. Seccomp is on and the two take turns. Raw output: `docs/results/2026-12-27-x86_64`.

| Measure | BloodVM | Firecracker | |
| --- | --- | --- | --- |
| `InstanceStart` to first guest instruction, configured 50 ms before, 36 MB kernel | 0.8-1.0 ms | 14-15 ms | 15-20x faster |
| The same without a pause, from launching the monitor | 14-15 ms | 16-18 ms | about level; exactly level in `compare.sh` |
| Launch to first guest instruction, config file, 4 KB kernel | 2.4-4.8 ms | 2.1-4.3 ms | level |
| Private memory per monitor | 323 kB | 261 kB | 1.2x more |
| Read 4 KiB | 31 us | 52 us | 1.7x faster |
| Write 4 KiB | 35 us | 49 us | 1.4x faster |
| Read 1 MiB into contiguous memory | 140 us | 171 us | 1.2x faster |
| Read 1 MiB into scattered pages | 209 us | 718 us | 3.4x faster |
| Ping | 49 us | 83 us | 1.7x faster |
| Smallest frames sent | 437,000/s | 282,000/s | 1.6x faster |
| Smallest frames received | 430,000/s | 419,000/s | level |
| Vsock round trip | 101 us | 99 us | level |
| Vsock connection, from the guest or the host | 309, 134 us | 367, 158 us | 1.2x faster, within the noise |
| `PUT /snapshot/load` to the first byte of a restored bare loop, 128 MiB | 6.5-11.6 ms | 8.1-13.7 ms | about 1.2x faster; not in every round |
| The same, 512 MiB | 6.4-13.6 ms | 7.5-16.9 ms | about 1.2x faster; not in every round |
| The same, Linux printing from a shell, 128 and 512 MiB | 10.2-28.0 ms | 10.1-34.7 ms | level: it varies more than the two differ |
| Load of a device register | 0.3 us | 10 us | no exit |
| Store to a device register | 11 us | 10 us | 0.9x: slower |

The restore rows give the range of the medians of 18 rounds of `tests/bench-restore.sh 30`. For the bare loop the ratio is the median of the rounds' ratios, and BloodVM had the lower median in 17 of the 18 at either size. 95th percentiles were 10-48 ms for BloodVM and 15-55 ms for Firecracker, Linux included. Six more rounds are not in the raw output: three were set aside because a test suite ran beside them, and in those 512 MiB was about level; three were a separate check of the first ones. With them it is 22 of 24 rounds at 128 MiB and 21 of 24 at 512 MiB.

With 32 requests at a time Firecracker's disk rate varied fourfold between rounds, so there is no result to give for that.

### arm64

Against the official Firecracker 1.19.0 binary, on 2026-12-26 with nothing else running. Both run in the same Linux guest, **nested on an M5 MacBook Air**, with seccomp on and taking turns. Bare-metal numbers will differ. Where a range is given, it is that of the rounds' medians. The raw output is in `docs/results`.

#### Startup and restore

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

#### Memory

Private memory of each of ten monitors beside idle 128 MiB guests, six rounds. What one more VM costs is this and its guest's memory; the program's code, 2.1 MB for BloodVM, is shared.

| | BloodVM | Firecracker |
| --- | --- | --- |
| Without a stray huge page | 272 kB | 164 kB |
| With one | 2.3 MB | 2.2 MB |
| Processes that got one, where Linux hands them out freely (`transparent_hugepage/enabled` is `always`) | 9 of 60, between 0 and 7 of 10 per round | 52 of 60 |

So BloodVM takes less on average on such a host, and more where huge pages must be asked for (`madvise`).

A bare C program that makes only the KVM calls every monitor needs takes 0.9 ms from launch to the first guest instruction, so no monitor can be much faster than 1.4 ms at that on this machine.

A restored Linux takes some 400 page faults before it prints, and nested KVM makes each one slow, so neither monitor controls that time.

#### Device I/O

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
| Snapshots on this Mac, and on KVM | `tests/snapshot.sh`, `tests/snapshot.sh kvm` |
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
