# BloodVM

A microVM monitor in [Blood](https://blood-lang.org) with Firecracker's API, command line and configuration format. It has no dependencies besides Blood's standard library.

It is young and unaudited: don't run untrusted guests on it. [docs/progress.md](docs/progress.md) says what works, what is missing and how it compares with Firecracker, including where it is slower.

```sh
tools/build-mac.sh             # macOS on Apple silicon
tools/build-linux.sh aarch64   # static Linux binaries, cross-built from macOS
.build/bloodvm --no-api --config-file vm.json
```

- [docs/architecture.md](docs/architecture.md): how it is built and why
- [docs/blood-notes.md](docs/blood-notes.md): what we learned about Blood
