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

**The kernel image is read, not mapped.** Mapping the file over guest memory looks cheaper but made guests boot eight times slower on nested KVM. The memory it goes into asks for huge pages first (`Region.fill_soon`), since all of it is about to be written: one page fault then does instead of 512, and the guest runs its kernel from huge pages. Where the host hands them out to everyone (`transparent_hugepage` at `always`) this changes nothing. The slowest starts are slower than without, probably because Linux then tidies its free memory first.

**Devices run on the vCPU that rings them.** There is no hand-off to an I/O thread, so a request costs no context switch. Each device has its own lock. The price: a vCPU waits for its own disk I/O, that is for reads that miss the host's page cache and writes it has no room for.

**Flushes have a thread of their own.** An `fsync` takes as long as the host's disk likes, and the vCPU would stand still for all of it. So each drive with `cache_type` `Writeback` has a thread, `bloodvm/flusher.blood`. The vCPU leaves the flush with the drive's model (`vmm.block.Flushes`) and runs on; the thread takes all that wait, syncs once without a lock, and answers them.

- Writes are finished when they are answered, so a sync that begins later covers them. A flush that comes during a sync waits for the next one.
- A reset empties the lists, so the thread finds nothing to answer in a queue that is no longer the device's.
- A file that `PATCH /drives` replaces meanwhile becomes the thread's, which syncs and closes it.
- `Board.quiesce` waits for the threads, so a snapshot never holds a flush under way. A pause takes as long as the `fsync` it finds.

The flush of a persistent memory device still runs on the vCPU.

**Network work is an exception too.** Transmitting on the vCPU was about ten times slower than Firecracker, so a doorbell (`ioeventfd`) wakes the main thread, which sends frames in batches while the guest runs on. It keeps looking for more in both directions until 30 us pass without a frame, at most 1 ms before other devices get a turn. The guest hears of sent frames in batches too: after a pause of 10 us, half a ring, or with a received frame. The price: each burst ends with up to 30 us of extra host CPU time. `tend_net` does this.

**The guest reads device registers without leaving.** On KVM each virtio device's registers are also a read-only page of guest memory (`host.Panel`), rewritten whenever the device changes. The kernel drops the usual interrupt acknowledgement, a store of 1. An interrupt otherwise costs two exits to the monitor, more than the work of a small request. The price: a store to a register takes 2 to 8 us longer when nested, and `InterruptStatus` keeps its queue bit after such an acknowledgement, so a driver told of a new configuration also looks at its queues. Guests map registers uncached, so each change is cleaned out of the host's cache by `host/clean.c`, an instruction Blood can't express. A hypervisor that can't do this falls back to exits.

**The transport doesn't know the models.** `vmm.virtio.Device` handles registers, features and queues, and `store` returns an `Event`. The board then lets the right model serve the queue. A model declares only the services it uses.

**PCI is a second front of the same device.** With `--enable-pci`, on KVM only, `vmm/virtio/pci.blood` turns a PCI driver's accesses into loads and stores of the registers virtio-mmio has. Queues, features and models don't know the difference. What a guest reads of configuration space is Firecracker's, byte for byte, but for the order of the devices.

- A function's configuration space counts as registers past those the guest sees, so whoever holds the device's lock serves both. `vmm.pci.Bus` has its own lock and knows only where each device's registers are.
- Registers are nowhere while the guest has memory decoding turned off, as the specification has it. Firecracker's stay where they were. So Linux can move a device here, and it finds no addresses that overlap on the way.
- Only network devices have an `ioeventfd` as doorbell, as with virtio-mmio. It moves along with their registers.
- Interrupts are messages (`KVM_SIGNAL_MSI`), sent from whichever thread finished the work. That takes no route per vector in KVM, and none to change when a guest rewrites its MSI-X table. On arm64 they pass an interrupt translation service (ITS) in the kernel.
- `pcie_hotplug_ports` gives the guest empty root ports. Nothing can be plugged into them yet.

**One hypervisor interface.** `host.Hypervisor` has a KVM layer and a Hypervisor.framework layer. The latter exists so the monitor can be developed on a Mac. It also boots a Linux/KVM guest hypervisor, in which the KVM backend and stock Firecracker are tested.

**A paused VM stands still.** While it is paused the main thread serves the API and nothing else: frames, vsock data, console input, timers and metrics wait for the resume, so nothing changes memory that a snapshot is about to save. `Board.quiesce` is the one place that stops the work of devices, and a thread that serves them must be stopped there.

**What a request names is opened at once.** Kernel, disks, taps and the vsock socket are opened by the request that names them, so that request reports what is wrong, as in Firecracker, and the VM uses that file even if another takes its name. `Opened` owns them until another takes their place or the process ends. A VM built ahead of the start only borrows them. Persistent memory is opened when the VM is built. Devices are found by their IDs, not by their place in the configuration.

**A snapshot is a state file and the guest's memory.** The state file starts with a magic number, version, platform and checksum. Restoring builds the board from the saved configuration, the way a start does, and then puts each model's saved state into it; a state that doesn't fit is refused. A new device must be added to `Board.save_devices` and `Board.restore`, or it would come back empty. Memory is mapped from its file, so loading doesn't depend on its size. A `Diff` writes only changed pages: KVM logs what the guest wrote, and `Region.noting` what the monitor wrote. Vsock connections end at a snapshot, as in Firecracker.

**On x86-64 the order of a restore matters.** `host/kvm_x86_state.blood` gives a vCPU its CPUID first, because that decides what else KVM accepts, then its registers, its local APIC, the model-specific registers and last the pending events. The I/O APIC hands interrupts to the local APICs, so every vCPU is complete before the interrupt controllers, the timer and the devices are. On arm64 it is the other way round: KVM refuses a GIC's state while a vCPU is busy. The clocks wait until the guest resumes: vCPU 0 sets the time stamp counter and KVM's clock together, the others follow it, and each sets its deadline timer after its counter. `clock_realtime` moves both clocks on by the wall time that passed, as the saving and the loading host tell it. So their clocks must agree: guest time is off by any difference, and if the loading host's clock is behind the time of the save, the option does nothing. Firecracker lets KVM do this and refuses the load if KVM gave no wall time at the save, as on hosts without a stable time stamp counter. A vCPU's state may only name the model-specific registers in `vmm/x86/cpu_save.blood`. A new one that guests can use must be added there, or it would be lost.

**Memory can be copied while the VM runs.** This is an addition to Firecracker's API, for VMs on KVM with `track_dirty_pages`. `PUT /snapshot/prepare {"mem_file_path": ...}` writes all memory to the file and answers when it is there. Then pause the VM, take a `Diff` snapshot to the same file, copy the disks, and resume: the file is a complete snapshot of that pause, and the `Diff` had to write only what changed since. The client keeps control of the pause, because disks must be copied during it.

- Each round of the copy begins with a pause in which the monitor asks KVM which pages have changed, and takes its own notes. It must be a pause: a device notes a page before it writes there, so a note taken in between would be lost with its write. The copying itself happens while the guest runs. Whatever the guest changes meanwhile counts as changed again, so a page copied half-written is copied once more.
- Up to five rounds follow each other, until one is small or no longer much smaller than the one before.
- The main thread copies at most 4 MiB at a time and serves the network and the API in between. It has the disk start on each piece at once and waits for it before it answers, so the `fsync` in the pause has little left to do.
- If the copy fails, or the client closes its connection or only its sending side, everything taken counts as changed again, and an older snapshot can still get its `Diff`. After a copy that succeeds, the next `Diff` belongs to the prepared file and to no other. Until it is done, `PUT /snapshot/create` is refused.
- The guest pays for the tracking: its first write to each page after a round takes a fault.

`Memory.save` and this share their code, `host.Copy`. `bloodvm/prepare.blood` has the rounds.

**Empty memory isn't saved.** A `Full` snapshot leaves a hole in the memory file for each page that is zero. Pages nobody touched aren't even looked at: `mincore` names those in memory. It can't tell an untouched page from a swapped one, so if the host has anything in swap, `/proc/self/pagemap` is asked instead. A jail has no `/proc`: there every page is read then. Old files are written over in place, with `fallocate` punching the holes. The file reads the same as Firecracker's. A `Diff` writes changed pages even if they are zero, because there a hole means "unchanged". `Memory.save` does this.

**Clones leave the holes in the file they run from.** On `tmpfs`, merely reading a hole through a mapping fills it, for good: a base snapshot would grow to the guest's full size, and later loads would find nothing to restore as huge pages. So a restored VM keeps its memory file open, and a `Full` snapshot asks it for its holes and skips those nobody has touched. Two cases are left. A guest that touches a hole too small to become fresh memory (below) fills that much of the file. And every page is read in a jail on a host with something in swap, or if the monitor may neither write nor own the file, since `mincore` then says that all of it is in memory. So let the monitor own a file on `tmpfs`.

**Holes in a memory file are restored as huge pages.** Runs of empty 2 MiB blocks are mapped as fresh private memory that asks for huge pages, so a guest writing to free memory takes one page fault for 2 MiB instead of 512. Until then they cost nothing. At most 256 runs, the longest, are mapped so; the others stay with the file, which is as correct and slower. Old snapshots without holes load as before. With `track_dirty_pages` or `"huge_pages": "None"` in the load this memory is made of small pages: KVM tracks no others, and a guest that touches little of many blocks takes up to 2 MiB for each. Memory the guest has used and freed isn't zero, so it isn't empty either. On `tmpfs`, looking for the holes takes some 0.2 ms for a file with 110 MiB of data. `Memory.map_file` does this.

**Memory that a restored guest gives back leaves the file.** Dropping such a page would bring its old contents back: the next snapshot of a clone would save them again, and shrinking a clone with the balloon would not make its snapshots smaller. So fresh memory is mapped over it, as in Firecracker. Each mapping amid the file's costs up to two of the 65,530 that Linux allows, so at most 20,000 smaller than 2 MiB are made; beyond that the pages are cleared and stay. A page leaves only once. With `2M` pages, a range that doesn't cover a whole page frees nothing and is cleared. `host/discard.blood` does this.

**Memory is shared only on request.** `mem_backend` of type `SharedMemfd` puts all guest memory in one file without a name, laid out like a snapshot's memory file and sealed against resizing, which would kill the monitor. The process at the other end of the socket gets a copy of its descriptor: at a boot as the last step before the guest runs, at a load together with the userfaultfd. If nobody listens at a boot, `InstanceStart` fails and may be tried again. Page faults cost more in such a file, so other guests don't use one. Memory given back is taken out of the file, for everyone. A `Full` snapshot asks the file, not the page table, what is in use, since the other process may have written pages that the monitor never touched. `Diff` snapshots don't see what that process writes. The setting isn't part of a snapshot. `host/backing.blood` does this.

**Another process may serve a drive.** A drive with a `socket` instead of a file belongs to the process that listens there, by the vhost-user protocol. Its features, size and whether the guest may write are read when the drive is configured, and again on a `PATCH` that names nothing else. Guest memory is then shared, all of it, as such a process can't be told less. When the driver is ready, the main thread sends the file, the place of the queue and two descriptors: one the guest's notification makes readable, one that interrupts the guest. From then on requests don't touch the monitor. Resetting the device takes the queue back first, which Firecracker can't. The backend has 3 seconds for each answer, where Firecracker waits for ever. If it dies, the guest's requests stay unanswered for good and the VM runs on, as with Firecracker; there is no reconnecting. Snapshots of such a VM are refused. `vmm/vhost_user.blood` has the messages, `host/vhost_user.blood` the socket and `bloodvm/served_disk.blood` the device.

**A working set prepares a restored guest's memory.** This is an addition to Firecracker's API, for Linux hosts. `PUT /snapshot/working-set {"path": ...}` on a restored VM, paused or running, lists the pages of the memory file it has used since the load. `"working_set_path"` in `PUT /snapshot/load` prepares those pages for the next VM:

- The host starts to read all of them at once, in large pieces, which helps a cold page cache.
- A 2 MiB block with at least half of its pages written is copied into a huge page before the load is answered. So it takes at most twice the memory it would have taken anyway. A lower limit is faster for scattered writes and far too expensive: at 16 pages, a guest that changed 3 MB took 52 MB.
- Other written pages get their private copy on the boot vCPU's thread before that vCPU runs. Neither the load nor a resume waits for it: orders from the main thread go first, between pieces of 2 MiB. After a resume, guest time and the other vCPUs go on meanwhile. Huge pages can't wait like that: devices are restored in the meantime and write to guest memory.
- Pages that were only read are read from disk and no more. Mapping them too saved nothing.

`/proc/self/pagemap` tells written pages (a private copy) from read ones (still the file's). The read ones are overcounted, because a fault also maps what the host has cached of the 16 pages around it. That costs a little reading and no private memory. A jail has no `/proc`, so make the list outside one, once per snapshot; it works inside like any other file. Opening `/proc` ahead for every jailed VM isn't worth that access.

A list costs memory: every clone gets a private copy of all the written pages, used or not. Record it when the guest has done the work each clone will do, and no more. A VM that was itself restored with a list has all of that list's pages again.

The list is untrusted and only advice. `vmm/working_set.blood` bounds its size and keeps every run inside guest memory; a list that fails this is ignored with a warning. A wrong one costs up to the guest's whole memory and the time to copy it, but the contents are the file's either way. It has no effect with a `Uffd` backend, whose memory can't be recorded either, and makes no huge pages where the restore of holes doesn't.

**A CPU template changes what KVM offers, before the monitor adds its own.** On x86-64 the changes go into KVM's CPUID table (`vmm/x86/template.blood`), then the usual adjustments follow, so a template can't break the topology or the APIC IDs. On arm64 they go to the registers of a new vCPU. The templates with names are short tables of our own (`vmm/x86/models.blood`), which `tests/templates.sh` compares with Firecracker's by their effect. A snapshot holds the result, so a restore applies no template. That is also why a template that changes a register snapshots don't hold can't be saved: the restored guest would silently get the host's value back.

**Nested virtualization isn't hidden.** An x86-64 guest sees VMX or SVM if the host's `kvm_intel` or `kvm_amd` module has `nested` on, as with Firecracker 1.19. The price: guests can then reach KVM's code for nested guests, which has had its share of bugs. Turn `nested` off on hosts that don't need it, or hide the feature with a template.

**Steal time has a fixed place.** On arm64 KVM writes each vCPU's to the start of the memory that drivers share, `vmm.layout.steal_time`, which guests never use for anything else. So a snapshot needn't say where it is, and an older one simply goes on without.

**An empty VM is ready while the API waits.** The first VM on a host makes KVM take over every CPU, which takes time. `create_blank` does that before a start or load asks for it. The price: every waiting monitor holds one empty VM.

**Orders, then a kick.** Each vCPU thread has an inbox. To interrupt a vCPU, put an order there and kick it. An order is never missed and a stray kick does nothing.

**A thread says the last words.** A signal can arrive anywhere, even inside the allocator, so the handler for a fatal one only writes to a pipe. On Linux a thread that otherwise sleeps reads it, logs the signal, writes the last metrics and leaves with Firecracker's exit code. If that takes over a second, because the process died holding a lock, the handler ends the process without them. A failed check in our own code is no signal: Blood prints where it is and aborts.

## Threads

- The main thread waits on host events (`attend` in `bloodvm/boot.blood`): vCPU reports, the console, the API socket, network and vsock descriptors.
- One thread per vCPU runs the guest and its device accesses.
- One thread per drive with a write cache flushes it.
- One more sleeps until a signal ends the process (`bloodvm/last_words.blood`).
- All but the last reach devices through `Board`, a reference-counted handle with one lock per device.

## Trust

The guest is hostile. Everything it writes is untrusted: ring indexes, addresses, lengths, headers. Read each field from guest memory once, then check it. A broken queue sets `NEEDS_RESET`; it never traps the monitor.
