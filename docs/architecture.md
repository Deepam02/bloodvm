# Architecture

BloodVM is one process per microVM. Three packages keep what can be proven pure apart from what touches the host:

| Package | Holds | May touch the host |
| --- | --- | --- |
| `vmm` | Device models, virtio, device tree, config, API parsing, MMDS | No: `caps: []` and no FFI, so the compiler rejects it |
| `host` | KVM, Hypervisor.framework, guest memory, disks, taps, sockets | Yes |
| `bloodvm` | The program: CLI, threads, wiring | Through `host` |

## Decisions

**Device models can't touch host memory.** A model sees guest addresses only, through the `vmm.Ram` service. Host work goes through services such as `vmm.Disk` that take guest *segments*. The `host` layer translates those to pointers and hands them straight to the kernel, so data moves without a copy and no device model holds a pointer. Tests provide `vmm.Ram.Memory` instead.

**The VM is built before anyone asks for it.** Firecracker creates the VM and loads the kernel inside `InstanceStart`. BloodVM does it once the API has been quiet for 2 ms and a kernel is set, so `InstanceStart` only sends the boot vCPU its entry point. A later configuration change takes the VM apart and builds a new one. If building fails, the start tries again and reports the error. The price: a configured VM that waits already holds its kernel in memory. `Control.await_start` and `run_vm` do this; `tests/staging.sh` checks it.

**The kernel image is read, not mapped.** Mapping the file over guest memory looks cheaper but made guests boot eight times slower on nested KVM.

**Devices run on the vCPU that rings them.** There is no hand-off to an I/O thread, so a request costs no context switch. Each device has its own lock. The price: a vCPU waits for its own disk I/O.

**Network work is the exception.** Transmitting on the vCPU was about ten times slower than Firecracker, so a doorbell (`ioeventfd`) wakes the main thread, which sends frames in batches while the guest runs on.

**The transport doesn't know the models.** `vmm.virtio.Device` handles registers, features and queues, and `store` returns an `Event`. The board then lets the right model serve the queue. A model declares only the services it uses.

**One hypervisor interface.** `host.Hypervisor` has a KVM layer and a Hypervisor.framework layer. The latter exists so the monitor can be developed on a Mac. It also boots a Linux/KVM guest hypervisor, in which the KVM backend and stock Firecracker are tested.

**Orders, then a kick.** Each vCPU thread has an inbox. To interrupt a vCPU, put an order there and kick it. An order is never missed and a stray kick does nothing.

## Threads

- The main thread waits on host events (`attend` in `bloodvm/boot.blood`): vCPU reports, the console, the API socket, network and vsock descriptors.
- One thread per vCPU runs the guest and its device accesses.
- Both reach devices through `Board`, a reference-counted handle with one lock per device.

## Trust

The guest is hostile. Everything it writes is untrusted: ring indexes, addresses, lengths, headers. Read each field from guest memory once, then check it. A broken queue sets `NEEDS_RESET`; it never traps the monitor.
