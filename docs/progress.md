# Progress

Status words: **verified** (a test ran and passed), **built** (compiles, not exercised), **missing**.

## Where it runs

| Host | Status |
| --- | --- |
| macOS, Apple silicon, Hypervisor.framework | verified |
| Linux arm64, KVM, nested inside the above | verified |
| Linux arm64, KVM, bare metal | not tested: no such machine |
| Linux x86_64, KVM | missing |

## Checks

| Check | Command |
| --- | --- |
| Unit tests | `blood test vmm` |
| Guest on this Mac | `tests/boot.sh` |
| Guest on nested KVM, next to Firecracker | `tests/kvm.sh` |

## Outstanding

See the parity table once the first feature wave is merged.
