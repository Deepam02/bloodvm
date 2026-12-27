# BloodVM

A microVM monitor in [Blood](https://blood-lang.org) with Firecracker's API, command line and configuration format. It has no dependencies besides Blood's standard library.

It is young and unaudited: don't run untrusted guests on it. [docs/progress.md](docs/progress.md) says what works, what is missing and how it compares with Firecracker, including where it is slower.

Building needs a Mac with Apple silicon and Blood 0.0.23 on the `PATH`; the Linux binaries also need Zig 0.17.1 in `.toolchain/zig`. Building on Linux itself is untested.

```sh
tools/build-mac.sh             # macOS on Apple silicon
tools/build-linux.sh x86_64    # static Linux binaries, or aarch64, cross-built from macOS
.build/bloodvm --no-api --config-file vm.json
```

## How fast it is

Next to Firecracker 1.19.0 on the same machine, taking turns, medians:

| | x86-64 (AMD EPYC 9355P) | arm64 (Apple M5) |
| --- | --- | --- |
| `InstanceStart` of a VM configured 50 ms before | 15-20x faster (0.8-1.0 ms against 14-15 ms) | 12-22x faster |
| Launch, configure and start at once | level | level |
| Read 1 MiB from disk into scattered pages | 3.4x faster | 5.7x faster |
| Read 4 KiB from disk | 1.7x faster | 1.6x faster |
| Ping | 1.7x faster | 1.6x faster |
| Smallest frames sent | 1.6x faster | 6.1x faster |
| Smallest frames received | level | 1.2x faster |
| Private memory per VM | 1.2x more | 1.7x more, or less: it depends on the host |

The first row is work done earlier, not less work: BloodVM builds the VM as soon as it is configured, so `InstanceStart` only lets it go. Both machines run KVM nested, in a virtual machine. On bare metal the I/O gains should be smaller; nobody has measured yet. [docs/progress.md](docs/progress.md) has all numbers and [docs/results](docs/results) the raw output.

Check it on your Linux machine, with [Firecracker's release](https://github.com/firecracker-microvm/firecracker/releases/tag/v1.19.0), a C compiler and Python 3:

```sh
tests/compare.sh path/to/bloodvm path/to/firecracker
```

## More

- [docs/architecture.md](docs/architecture.md): how it is built and why
- [docs/blood-notes.md](docs/blood-notes.md): what we learned about Blood
