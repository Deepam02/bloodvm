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

**Network work is the exception.** Transmitting on the vCPU was about ten times slower than Firecracker, so a doorbell (`ioeventfd`) wakes the main thread, which sends frames in batches while the guest runs on. It keeps looking for more in both directions until 30 us pass without a frame, at most 1 ms before other devices get a turn. The guest hears of sent frames in batches too: after a pause of 10 us, half a ring, or with a received frame. The price: each burst ends with up to 30 us of extra host CPU time. `tend_net` does this.

**The guest reads device registers without leaving.** On KVM each virtio device's registers are also a read-only page of guest memory (`host.Panel`), rewritten whenever the device changes. The kernel drops the usual interrupt acknowledgement, a store of 1. An interrupt otherwise costs two exits to the monitor, more than the work of a small request. The price: a store to a register takes 2 to 8 us longer when nested, and `InterruptStatus` keeps its queue bit after such an acknowledgement, so a driver told of a new configuration also looks at its queues. Guests map registers uncached, so each change is cleaned out of the host's cache by `host/clean.c`, the one instruction Blood can't express. A hypervisor that can't do this falls back to exits.

**The transport doesn't know the models.** `vmm.virtio.Device` handles registers, features and queues, and `store` returns an `Event`. The board then lets the right model serve the queue. A model declares only the services it uses.

**One hypervisor interface.** `host.Hypervisor` has a KVM layer and a Hypervisor.framework layer. The latter exists so the monitor can be developed on a Mac. It also boots a Linux/KVM guest hypervisor, in which the KVM backend and stock Firecracker are tested.

**A snapshot is a state file and the guest's memory.** The state file starts with a magic number, version, platform and checksum. Restoring builds the board from the saved configuration, the way a start does, and then puts each model's saved state into it; a state that doesn't fit is refused. A new device must be added to `Board.save_devices` and `Board.restore`, or it would come back empty. Memory is mapped from its file, so loading doesn't depend on its size. A `Diff` writes only changed pages: KVM logs what the guest wrote, and `Region.noting` what the monitor wrote. Vsock connections end at a snapshot, as in Firecracker.

**On x86-64 the order of a restore matters.** `host/kvm_x86_state.blood` gives a vCPU its CPUID first, because that decides what else KVM accepts, then its registers, its local APIC, the model-specific registers and last the pending events. The I/O APIC hands interrupts to the local APICs, so every vCPU is complete before the interrupt controllers, the timer and the devices are. On arm64 it is the other way round: KVM refuses a GIC's state while a vCPU is busy. The clocks wait until the guest resumes: vCPU 0 sets the time stamp counter and KVM's clock together, the others follow it, and each sets its deadline timer after its counter. `clock_realtime` moves both clocks on by the wall time that passed, as the saving and the loading host tell it. So their clocks must agree: guest time is off by any difference, and if the loading host's clock is behind the time of the save, the option does nothing. Firecracker lets KVM do this and refuses the load if KVM gave no wall time at the save, as on hosts without a stable time stamp counter. A vCPU's state may only name the model-specific registers in `vmm/x86/cpu_save.blood`. A new one that guests can use must be added there, or it would be lost.

**An empty VM is ready while the API waits.** The first VM on a host makes KVM take over every CPU, which takes time. `create_blank` does that before a start or load asks for it. The price: every waiting monitor holds one empty VM.

**Orders, then a kick.** Each vCPU thread has an inbox. To interrupt a vCPU, put an order there and kick it. An order is never missed and a stray kick does nothing.

## Threads

- The main thread waits on host events (`attend` in `bloodvm/boot.blood`): vCPU reports, the console, the API socket, network and vsock descriptors.
- One thread per vCPU runs the guest and its device accesses.
- Both reach devices through `Board`, a reference-counted handle with one lock per device.

## Trust

The guest is hostile. Everything it writes is untrusted: ring indexes, addresses, lengths, headers. Read each field from guest memory once, then check it. A broken queue sets `NEEDS_RESET`; it never traps the monitor.
