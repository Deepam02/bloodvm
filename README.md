# BloodVM

[![CI](https://github.com/Deepam02/bloodvm/actions/workflows/ci.yml/badge.svg)](https://github.com/Deepam02/bloodvm/actions/workflows/ci.yml)

BloodVM is a virtual machine monitor for microVMs, written from scratch in [Blood](https://blood-lang.org). It speaks [Firecracker](https://github.com/firecracker-microvm/firecracker)'s API and takes its command line and configuration files, so existing tools can drive it. It has no dependencies besides Blood's standard library.

> **Experimental.** BloodVM has not had a security audit. Don't run untrusted guests on it yet.

## Features

- Linux guests on KVM (x86-64 and arm64) and on macOS with Apple silicon
- Virtio block, network, vsock, entropy, balloon, persistent memory and memory hotplug, over MMIO or PCI
- Up to 64 vCPUs, and Firecracker's CPU templates, custom or by name
- Drives served by another process (vhost-user), and guest memory shared with one
- Full and differential snapshots, restored from a file or by a page fault handler
- Metadata service, rate limiters, logs and metrics
- Seccomp filters on by default, and a jailer

[docs/status.md](docs/status.md) lists what is tested and what is missing. The largest gaps are adding devices to a running VM, snapshots with PCI and an asynchronous block I/O engine: `Async` drives are served like `Sync` ones.

## Quickstart

On Linux with KVM, x86-64 or arm64. This downloads BloodVM and some 150 MB of guest, Ubuntu 24.04 from Firecracker's public test images, and boots it. You need write access to `/dev/kvm`: `sudo usermod -aG kvm $USER`, then log in again.

```sh
mkdir bloodvm-quickstart && cd bloodvm-quickstart
arch=$(uname -m)
curl -fsSL https://github.com/Deepam02/bloodvm/releases/download/v0.2.0/bloodvm-v0.2.0-$arch.tgz | tar xz --strip-components 1
guest=https://s3.amazonaws.com/spec.ccfc.min/firecracker-ci/20261223-b7cee793f541-0/$arch
curl -fsSL -o kernel $guest/vmlinux-6.1.188
curl -fsSL -o ubuntu.squashfs $guest/ubuntu-24.04.squashfs
cat > vm.json <<'EOF'
{
  "boot-source": {"kernel_image_path": "kernel", "boot_args": "console=ttyS0 reboot=k panic=1"},
  "drives": [{"drive_id": "root", "path_on_host": "ubuntu.squashfs", "is_root_device": true, "is_read_only": true}],
  "machine-config": {"vcpu_count": 2, "mem_size_mib": 512}
}
EOF
./bloodvm --no-api --config-file vm.json
```

You are logged in as root on the guest's console. `reboot` ends the VM.

## Performance

Compared with Firecracker 1.19.0 on the same machine, taking turns, medians:

| | x86-64 (AMD EPYC 9355P) | arm64 (Apple M5) |
| --- | --- | --- |
| `InstanceStart`, configured 50 ms ahead | 19x faster | 12-21x faster |
| Launch, configure and start at once | 2x faster (8-10 ms against 18-19 ms) | level, or up to 1.3x slower |
| The slowest 5% of those launches | 1.4-1.7x slower | level, or up to 2.5x slower |
| Boot Linux | 1.1-1.2x faster | level |
| Longest standstill of a busy VM for its first snapshot, copied ahead | 14x shorter or more (13-15 ms against 213-233 ms) | 11x shorter or more |
| First use of free memory after a restore | 6.5x faster | 8.5x faster |
| Full snapshot | 3x faster | 3x faster |
| Size of a full snapshot, 512 MiB guest | 4.5x smaller | 4.6x smaller |
| Read 1 MiB from disk into scattered pages | 3.3x faster | 5.6x faster |
| Read 4 KiB from disk, one at a time | 1.4x faster | 1.6x faster |
| Read 4 KiB from disk, 32 at a time | 1.1x slower | 1.6x faster |
| Ping | 1.6x faster | 1.6x faster |
| Restore until the guest answers | 1.1x slower | 1.3x faster |
| Private memory of the monitor | 1.6x more | 2.4x more |

- The short standstill uses `PUT /snapshot/prepare`, an addition to Firecracker's API that copies memory while the VM runs. It needs `track_dirty_pages`.
- Launching at once and the first use of free memory need huge pages on the host (`transparent_hugepage` at `madvise` or `always`).
- `InstanceStart` is fast because BloodVM builds the VM as soon as it is configured. That helps those who configure VMs ahead of time.
- Both machines run KVM nested, inside a virtual machine. Bare metal has not been measured, and gains that come from fewer VM exits should be smaller there.

[docs/benchmarks.md](docs/benchmarks.md) has the method and all results. To measure the start of a VM on your own Linux machine, with [Firecracker's release](https://github.com/firecracker-microvm/firecracker/releases/tag/v1.19.0), a C compiler and Python 3:

```sh
tests/compare.sh path/to/bloodvm path/to/firecracker
```

## Building

On Linux, or on a Mac with Apple silicon. Building for Linux also needs Clang.

```sh
tools/setup.sh                 # Blood and Zig, into .toolchain
export PATH="$PWD/.toolchain/blood/bin:$PATH"
tools/build-linux.sh x86_64    # static Linux programs, or aarch64
tools/build-mac.sh             # for macOS, on a Mac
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
