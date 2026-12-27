# BloodVM

BloodVM is a virtual machine monitor for microVMs, written from scratch in [Blood](https://blood-lang.org). It speaks [Firecracker](https://github.com/firecracker-microvm/firecracker)'s API and takes its command line and configuration files, so existing tools can drive it. It has no dependencies besides Blood's standard library.

> **Experimental.** BloodVM has not had a security audit. Don't run untrusted guests on it yet.

## Features

- Linux guests on KVM (x86-64 and arm64) and on macOS with Apple silicon
- Virtio block, network, vsock, entropy, balloon, persistent memory and memory hotplug
- Full and differential snapshots, restored from a file or by a page fault handler
- Metadata service, rate limiters, logs and metrics
- Seccomp filters on by default, and a jailer

[docs/status.md](docs/status.md) lists what is tested and what is missing. The largest gaps are CPU templates, PCI and asynchronous block I/O.

## Performance

Compared with Firecracker 1.19.0 on the same machine, taking turns, medians:

| | x86-64 (AMD EPYC 9355P) | arm64 (Apple M5) |
| --- | --- | --- |
| First use of free memory after a restore | 6-7x faster | 8.8x faster |
| Longest standstill of a busy VM for its first snapshot, copied ahead | 12x shorter (24-27 ms against 299-323 ms) | 16x shorter or more |
| Full snapshot | 3-4x faster | 3x faster |
| Size of a full snapshot, 512 MiB guest | 4.5x smaller | 4.6x smaller |
| Read 1 MiB from disk into scattered pages | 3.4x faster | 5.7x faster |
| Read 4 KiB from disk | 1.7x faster | 1.6x faster |
| Ping | 1.7x faster | 1.6x faster |
| `InstanceStart`, configured 50 ms ahead | 15-20x faster | 12-22x faster |
| Launch, configure and start at once | level | level |
| Restore until the guest answers | level | up to 1.4x faster |
| Private memory of the monitor | 1.2x more | 1.7x more |

- The short standstill uses `PUT /snapshot/prepare`, an addition to Firecracker's API that copies memory while the VM runs. It needs `track_dirty_pages`.
- First use of free memory needs huge pages on the host (`transparent_hugepage` at `madvise` or `always`).
- `InstanceStart` is fast because BloodVM builds the VM as soon as it is configured. That helps those who configure VMs ahead of time.
- Both machines run KVM nested, inside a virtual machine. Bare metal has not been measured, and gains that come from fewer VM exits should be smaller there.

[docs/benchmarks.md](docs/benchmarks.md) has the method and all results. To measure the start of a VM on your own Linux machine, with [Firecracker's release](https://github.com/firecracker-microvm/firecracker/releases/tag/v1.19.0), a C compiler and Python 3:

```sh
tests/compare.sh path/to/bloodvm path/to/firecracker
```

## Building

Building needs a Mac with Apple silicon and Blood 0.0.23 on the `PATH`. The Linux binaries also need Zig 0.17.1 in `.toolchain/zig`. Building on Linux is untested.

```sh
tools/build-mac.sh             # macOS
tools/build-linux.sh x86_64    # static Linux binary; or aarch64
```

## Usage

```sh
bloodvm --no-api --config-file vm.json     # start a VM from a file
bloodvm --api-sock /tmp/bloodvm.sock       # or configure it through the API
```

The API is Firecracker's: see [its documentation](https://github.com/firecracker-microvm/firecracker/blob/v1.19.0/docs/getting-started.md).

## Documentation

- [Architecture](docs/architecture.md)
- [Status and tests](docs/status.md)
- [Benchmarks](docs/benchmarks.md)
- [Notes on Blood](docs/blood-notes.md)

## License

[MIT](LICENSE)
