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
| Flushes of `Writeback` drives by a thread of their own: the vCPU runs on, also through resets, pauses, snapshots and changes of the file | verified, see `tests/flush.sh`. Reads, writes and the flushes of persistent memory still run on the vCPU, so a guest that writes faster than the host's disk can still stand still for tens of milliseconds, longer than under Firecracker |
| Network and rate limiters | verified on Linux |
| Devices behind PCI (`--enable-pci`), with empty root ports (`pcie_hotplug_ports`) | verified on KVM, arm64 and x86-64; refused on macOS |
| With PCI: snapshots, adding and removing devices of a running VM | missing, refused |
| Up to 64 vCPUs; device order, kernel command line, limits, vCPU thread names, reasons for failures in the log | verified on arm64 and x86-64: as in Firecracker, see `tests/process.sh` |
| Files, taps and the vsock socket are opened by the request that names them | verified: refusals read as in Firecracker, see `tests/parity.sh` |
| A paused VM does no device work | verified: its memory doesn't change while frames arrive |
| Rate limiter for serial output | verified next to Firecracker, also after a restore, see `tests/serial.sh` |
| Vsock | verified |
| Balloon, pmem, memory hotplug | verified, with resizing, statistics and hinting through the API |
| API, logger, metrics | verified on arm64 and x86-64: 2 of 382 test requests are answered differently, see `tests/parity.expected` |
| Errors in the command line and the configuration file, and their exit codes | verified: the same words as Firecracker's in 55 cases, see `tests/failures.sh` |
| Logger: levels, module filter, origin | verified in 14 cases, see `tests/failures.sh`. Lines name Firecracker's modules, so filters keep working, but our source files, with `?` for the line |
| Fatal signals: exit codes, log, last metrics | verified, see `tests/signals.sh` |
| Metrics that can't be written | verified: the refusal and the log |
| Jailer | verified: the same jail, process and, for 36 mistakes, words and leftovers as Firecracker's, see `tests/jailer.sh`. It gives no `/dev/nitro_enclaves` |
| Seccomp filters | verified |
| Nitro Enclaves, host devices passed through | not built. Requests for them are read and refused in Firecracker's words, except that `PUT /enclave` fails at once instead of at the start |
| Seccomp filter files | verified: Firecracker runs with a file from our `seccompiler`, and we read those from Firecracker's. Filters made for Firecracker lack calls that BloodVM makes, though: it stops at the first one and names it. Files from BloodVM 0.1 still work |
| Metadata service (MMDS) | verified on Linux: V1 and V2 answer a guest as Firecracker does. The Mac has no network to reach it by |
| Memory given back by a restored guest is freed and empty | verified on KVM, arm64 and x86-64 |
| Huge pages (`2M`, `Transparent`) | verified on Linux |
| Snapshots: `Full` and `Diff`, all devices, overrides, memory from a file | verified on arm64, on both hypervisors, and on x86-64 |
| Snapshots: `Full` ones leave out empty memory, and leave a clone's own memory file sparse | verified on arm64, on both hypervisors |
| Snapshots: empty memory is restored as huge pages, also with `"huge_pages": "Transparent"` in the load | verified on KVM, arm64 and x86-64 |
| Snapshots: copying memory while the VM runs (`PUT /snapshot/prepare`), which Firecracker doesn't have | verified on KVM, arm64 and x86-64; refused on macOS and without `track_dirty_pages` |
| Snapshots: working sets, which Firecracker doesn't have | verified on KVM, arm64 and x86-64, also a list used in a jail, where recording one is refused |
| Snapshots: memory from a page fault handler (`Uffd`), also onto and from `2M` pages. It hears of memory given back | verified on x86-64; built on arm64, where the test host's kernel has no userfaultfd |
| Guest memory shared with another process (`SharedMemfd`) from the start | verified on KVM, arm64 and x86-64 |
| Snapshots: `SharedMemfd`, which adds a page fault handler | verified on x86-64; built on arm64, for the same reason |
| Snapshots: `clock_realtime` | verified on x86-64, where it goes by the hosts' wall clocks, unlike in Firecracker: see `docs/architecture.md`; refused on arm64, as in Firecracker |
| Snapshots: loading on another x86-64 host than the one that took them, AMX, shadow stacks, scaling the TSC | built: there is one test machine, and its KVM offers guests neither AMX nor shadow stacks |
| CPU templates: custom ones through `PUT /cpu-config` and a configuration file, checks of `kvm_capabilities` | verified on x86-64 (AMD) and arm64: a guest sees the same CPUID leaves, model-specific registers or ID registers as under Firecracker |
| CPU templates: `T2`, `T2S`, `T2CL`, `T2A`, `C3` and `V1N1` | built: they equal Firecracker's, and hosts they are not for are refused, but no processor they are for was at hand. SVE was not either |
| Snapshots with a CPU template | verified, except for templates that change `vcpu_features` or a model-specific register that snapshots don't hold: those are refused |
| CPU caches and steal time in arm64 guests | verified, steal time across a snapshot too |
| Guests that run guests of their own | on Linux the host's `kvm` module decides, as with Firecracker 1.19; snapshots of such a guest are refused on x86-64 |
| Async I/O engine | accepted, but served like `Sync`: the vCPU that asks does the I/O. The log says so |
| More than one queue per drive, discard, rate limiters of pmem | missing, refused |
| Snapshots with `--nested` | missing, refused |
| Drives served by another process (vhost-user, `socket`) | verified on KVM, arm64 and x86-64. Without the `vhost_user_*` metrics; refused with PCI |

## Checks

| Check | Command |
| --- | --- |
| Unit tests | `blood test vmm`, `blood test host` |
| Guest on this Mac | `tests/boot.sh`, `tests/bare.sh` |
| API and staging on this Mac | `tests/api.sh`, `tests/staging.sh` |
| Benchmarks next to Firecracker | `tests/bench.sh`, `tests/bench-restore.sh`, `tests/bench-io.sh` |
| Snapshots on this Mac, and on KVM | `tests/snapshot.sh`, `tests/snapshot.sh kvm` |
| Snapshots of a busy guest, on KVM next to Firecracker | `tests/live.sh` |
| Python and Node.js on Ubuntu, on Linux next to Firecracker | `tests/workload/image.sh`, `tests/workload/run.py` |
| What a guest learns of its processor, on KVM next to Firecracker | `tests/cpu.sh` |
| The CPU templates with names, next to Firecracker's sources | `tests/templates.sh FIRECRACKER_CHECKOUT` |
| The README's quickstart, and the terminal, on Linux | `tests/quickstart.sh`, `tests/terminal.sh` |
| Guest memory: given back, from a page fault handler, shared; drives served by another process | `tests/memory.sh` (needs `PROGRAMS="bloodvm probe"` built) |
| On nested KVM next to Firecracker | `tests/kvm.sh`, `tests/process.sh`, `tests/net.sh`, `tests/parity.sh`, `tests/failures.sh`, `tests/signals.sh`, `tests/serial.sh`, `tests/mmds.sh`, `tests/hugepages.sh`, `tests/jailer.sh`, `tests/seccomp.sh`, `tests/flush.sh` |

The nested suites and benchmarks also run on any Linux machine with KVM that you reach by SSH. There they need root or `sudo`, `tar` and `unshare`:

```sh
tools/fetch-x86.sh          # once: some 60 MB into .assets/x86_64
PROGRAMS="bloodvm seccompiler jailer probe" tools/build-linux.sh x86_64
ARCH=x86_64 LINUX_HOST="ssh root@machine" tests/kvm.sh
```

`PCI=1` before `tests/kvm.sh`, `tests/net.sh`, `tests/mmds.sh` or `tests/bench-io.sh` puts the devices of both monitors behind PCI.

On that machine itself, `tests/ci.sh kvm net` runs them, and `tests/ci.sh kvm-pci` with PCI. GitHub Actions does so for every commit on x86-64, together with the unit tests and the quickstart; the arm64 suites run on a Mac by hand.

`tests/hugepages.sh` reserves huge pages on that machine. On x86-64 `tests/snapshot.sh kvm` also restores a guest of 3.5 GiB, which takes 8 GB of memory and 7 GB of disk there.

## Outstanding

- The missing rows above.
- Once, on arm64, one of eight vsock connections that a guest opened right after a restore failed or gave wrong data (`vsock-after-count` in `tests/snapshot.sh kvm`). The cause is unknown; it didn't happen again in the next four runs.
- Metrics count frames and bytes per interface, but not queue events, missing buffers or the latency of tap writes.
- The log doesn't have Firecracker's `Received KVM_SYSTEM_EVENT` line when an arm64 guest resets.
- arm64 guests see virtio interrupts four lines higher than under Firecracker.
- Serial output that a stalled reader leaves no room for is lost, as in Firecracker.
- Runs on bare-metal Linux and on Intel processors.
