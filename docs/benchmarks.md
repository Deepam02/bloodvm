# Benchmarks

All of them compare with Firecracker's own release binary on the same machine, with the same guest, taking turns, and with both monitors' seccomp filters on. Losses are listed too. Nothing has been measured on bare metal or on Intel processors yet.

`tests/compare.sh BLOODVM FIRECRACKER` measures the start of a VM on any Linux machine with KVM in half a minute. The others run there from a Mac, as [status.md](status.md#checks) describes.

## Version 0.2.0

Measured on 2026-12-31 with the two machines described below and nothing else running: `tests/bench.sh 60`, `tests/bench-restore.sh 11`, `tests/bench-io.sh 7`, `tests/flush.sh 5` and `tests/live.sh 9`. Medians; a range is that of the rounds' medians. [Raw output](results/2026-12-31-v0.2). The later sections were measured with 0.1 and go into more detail; PCI is from a build shortly before 0.2.0.

On x86-64 the rows about starting, booting and memory are from the released code. The others were measured the same day just before kernels were copied into huge pages; [on another machine](#a-slower-x86-64-machine) everything was measured with the released code. All of arm64 is from the released code.

| Measure | x86-64: BloodVM | Firecracker | | arm64: BloodVM | Firecracker | |
| --- | --- | --- | --- | --- | --- | --- |
| `InstanceStart` to first guest instruction, configured 50 ms before, 36 MB kernel | 0.97-1.05 ms | 19-20 ms | 19x faster | 0.86-1.02 ms | 13-20 ms | 12-21x faster |
| The same without a pause, from launching the monitor | 8.2-9.6 ms | 18-19 ms | 2.0-2.2x faster | 3.9-6.9 ms | 4.0-5.6 ms | level, or up to 1.3x slower |
| The slowest twentieth of those (p95) | 30-37 ms | 21-22 ms | 1.4-1.7x slower | 10-17 ms | 4-18 ms | level, or up to 2.5x slower |
| Boot Linux and let it reboot, which ends the monitor | 702-740 ms | 815-846 ms | 1.1-1.2x faster | 75-77 ms | 77-80 ms | level |
| Launch to first guest instruction, config file, 4 KB kernel | 3.2-3.6 ms | 3.0-3.2 ms | level, or up to 1.2x slower | 1.5-2.7 ms | 1.8-2.4 ms | between 1.4x faster and 1.3x slower |
| Private memory per monitor, without a stray huge page | 424 kB | 260 kB | 1.6x more | 404 kB | 168 kB | 2.4x more |
| Memory of a whole idle VM of 128 MiB, guest included | 49 MB | 46-47 MB | 1.05x more | 41 MB | 43 MB | 1.04x less |
| First write to 256 MiB of memory that was free in the snapshot | 0.24 s | 1.53 s | 6.5x faster | 0.23 s | 1.92 s | 8.5x faster |
| `Full` snapshot of 512 MiB to a new file on `tmpfs` | 33 ms | 102 ms | 3.1x faster | 16 ms | 49 ms | 3.0x faster |
| Its size on disk | 114 MiB | 512 MiB | 4.5x smaller | 112 MiB | 512 MiB | 4.6x smaller |
| Load until the API answers | 2.8 ms | 2.1 ms | 1.3x slower | 0.7 ms | 1.1 ms | 1.4x faster |
| Load until the guest answers | 10.7 ms | 9.7 ms | 1.1x slower | 20 ms | 25 ms | 1.3x faster |
| Longest standstill of a busy VM, first snapshot, copied ahead | 13-15 ms | 213-233 ms | 14x shorter or more | 4-6 ms | 58-161 ms | 11x shorter or more |
| The same with a `Full` snapshot | 72-83 ms | 213-233 ms | 2.6x shorter or more | 32-67 ms | 58-161 ms | between level and 5x shorter |
| Read 4 KiB, one at a time | 36 us | 52 us | 1.4x faster | 107 us | 169 us | 1.6x faster |
| Write 4 KiB, one at a time | 36 us | 53 us | 1.5x faster | 107 us | 167 us | 1.6x faster |
| Read 4 KiB, 32 at a time | 250,000/s | 280,000/s | 0.9x: slower | 173,000/s | 107,000/s | 1.6x faster |
| Write 4 KiB, 32 at a time | 223,000/s | 251,000/s | 0.9x: slower | 172,000/s | 108,000/s | 1.6x faster |
| Read 1 MiB into contiguous memory | 154 us | 156 us | level | 136 us | 201 us | 1.5x faster |
| Read 1 MiB into scattered pages | 221 us | 724 us | 3.3x faster | 253 us | 1425 us | 5.6x faster |
| Ping | 56 us | 91 us | 1.6x faster | 103 us | 170 us | 1.6x faster |
| Vsock round trip | 55 us | 83 us | 1.5x faster | 158 us | 231 us | 1.5x faster |
| Smallest frames sent | 537,000/s | 395,000/s | 1.4x faster | 1,690,000/s | 299,000/s | 5.7x faster |
| Smallest frames received | 691,000/s | 691,000/s | level | 1,870,000/s | 1,510,000/s | 1.2x faster |

More private memory than 0.1 needed is the price of this version: it was 323 kB on x86-64 and 272 kB on arm64.

Launches at once got faster on x86-64 because the kernel is copied into huge pages, which Linux gives there only to programs that ask. Before that they took 17-20 ms, level with Firecracker. The host on arm64 gives huge pages to everyone, so nothing changed there. The gain depends on the host having free memory in one piece: with fragmented memory launches took 14-18 ms against 23-29 ms for Firecracker, in a run that isn't among the raw output. The slowest launches became slower than Firecracker's, probably because Linux then tidies its memory first.

### A slower x86-64 machine

The same virtual machine was later moved to another host, an AMD EPYC of unknown model that takes up to twice as long for everything. The released code was measured there from end to end:

| Measure | BloodVM | Firecracker | |
| --- | --- | --- | --- |
| `InstanceStart`, configured 50 ms before | 0.94-1.01 ms | 26-33 ms | 26-35x faster |
| The same without a pause, from launching the monitor | 8.0-12.7 ms | 26-36 ms | 2.8-3.4x faster |
| The slowest twentieth of those (p95) | 20-61 ms | 31-54 ms | between 2.6x faster and 2.0x slower |
| Boot Linux and let it reboot | 0.95-1.04 s | 1.18-1.23 s | 1.2-1.3x faster |
| Launch, config file, 4 KB kernel | 3.9-5.1 ms | 3.3-3.9 ms | 1.1-1.4x slower |
| First write to 256 MiB of memory that was free in the snapshot | 0.71 s | 4.76 s | 6.7x faster |
| `Full` snapshot of 512 MiB | 52 ms | 195 ms | 3.8x faster |
| Load until the API answers | 4.6 ms | 3.3 ms | 1.4x slower |
| Load until the guest answers | 25 ms | 25 ms | level |
| Longest standstill of a busy VM, first snapshot, copied ahead | 25-28 ms | 571-1102 ms | 20x shorter or more |
| Read 4 KiB, one at a time | 68 us | 107 us | 1.6x faster |
| Read 4 KiB, 32 at a time | 118,000/s | 128,000/s | 0.9x: slower |
| Ping | 134 us | 150 us | 1.1x faster |

`InstanceStart` had outliers there: the p95 of its three rounds was 51, 22 and 2.8 ms, against 30, 33 and 82 ms for Firecracker.

### How long a flush stops a guest

A guest with one vCPU writes and calls `fsync` over and over on a `Writeback` drive, and meanwhile either spins or sleeps for a millisecond at a time. The disk is the machine's own on x86-64. On arm64 it is made slow on purpose, so that an `fsync` takes 208 ms.

| Worst of a run, median of five | x86-64: BloodVM | Firecracker | arm64: BloodVM | Firecracker |
| --- | --- | --- | --- | --- |
| Gap of a spinning CPU | 7.0 ms | 4.0 ms | 0.30 ms | 0.26 ms |
| Lateness of a 1 ms timer | 6.3 ms | 2.6 ms | 1.9 ms | 8.2 ms |

Before flushes had a thread of their own, an earlier run gave 64 and 51 ms on x86-64, and 845 and 219 ms on arm64. Firecracker still stops a spinning CPU for less time, since BloodVM's reads and writes stay on the vCPU. These worst cases vary: one of the earlier x86-64 runs with the thread still had a timer late by 55 ms, and Firecracker's 8.2 ms on arm64 was 1.2 ms in another run.

## x86-64

Against the official Firecracker 1.19.0 binary on 2026-12-27, in a cloud virtual machine: 4 vCPUs of an AMD EPYC 9355P, 8 GB, Ubuntu 24.04, Linux 7.0. KVM is therefore **nested, and the processor is shared** with other customers, so times vary from round to round. Seccomp is on and the two take turns. Raw output: [results/2026-12-27-x86_64](results/2026-12-27-x86_64).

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

### Snapshots of a Linux guest

`tests/bench-restore.sh 11`: a guest of 512 MiB with 113 MiB in use, files on `tmpfs` unless it says otherwise, huge pages on request (`madvise`). Ranges are those of the rounds' medians: [first run](results/2026-12-27-x86_64/bench-snapshots.txt) and [four more rounds, each from new snapshots](results/2026-12-27-x86_64/bench-snapshots-again.txt).

| Measure | BloodVM | Firecracker | |
| --- | --- | --- | --- |
| First write to 256 MiB of memory that was free in the snapshot | 0.50-0.59 s | 3.70-3.73 s | 6-7x faster |
| `Full` snapshot to a new file | 33-41 ms | 121-137 ms | 3-4x faster |
| The same over an old file | 15-20 ms | 55-57 ms | 3-4x faster |
| `Full` snapshot to a new file on ext4 | 163-220 ms | 564-670 ms | 3x faster |
| Its size on disk | 114 MiB | 512 MiB | 4.5x smaller |
| Load until the API answers | 3.1-4.3 ms | 2.9-3.6 ms | level, or up to 1.4x slower |
| Load until the guest answers | 26-35 ms | 33-35 ms | about level |
| Then 800 runs of 2 or 3 scattered pages, a third written | 61-69 ms | 66-71 ms | level |
| Then writing 16 MiB of old memory | 212-215 ms | 211-214 ms | level |
| Memory of an idle clone, with its share of the file (Pss) | 1.9 MB | 2.0 MB | level |

With a working set that lists exactly this work, which is the best case, the 16 MiB take 5.6 ms. From a cold page cache on ext4 the first three steps together take 0.25 s instead of 0.72 s, and 0.72 s in Firecracker. In return the load answers after 8 ms instead of 4, or 150 ms instead of 10 with a cold cache, and an idle clone has 25 MB of private memory instead of 0.8 MB. For pages that aren't on the list nothing gets faster.

The raw output also has a guest of 128 MiB whose shell prints without end. Its first byte comes after some 4 ms or some 57 ms with either monitor, depending on the moment its snapshot was taken. Each run restores one snapshot many times, so a single run says nothing there, even where one monitor seems 15 times faster.

### How long a busy VM stands still

`tests/live.sh 9`: a guest of 512 MiB that has filled 200 MiB and keeps writing to random pages of 64 MiB, with `track_dirty_pages` on. The guest itself reports the longest time it stood still, pauses during the copy included. Later ones are medians of nine snapshots of one VM, first ones are single measurements; ranges are those of three rates of writing, from none to as fast as it can. [Raw output](results/2026-12-27-live/x86_64.txt).

| Longest standstill for a complete snapshot | BloodVM, copied ahead | BloodVM, `Full` | Firecracker, `Full` |
| --- | --- | --- | --- |
| First snapshot of the VM | 24-27 ms | 104-131 ms | 299-323 ms |
| Later ones | 5.0-8.6 ms | 87-95 ms | 147-156 ms |
| First, files on ext4 | 24-30 ms | 254-359 ms | 756-972 ms |
| Later ones, files on ext4 | 11-22 ms | 239-328 ms | 492-656 ms |

The first line is what matters to a VM that is snapshotted once. There, most of BloodVM's pause is KVM listing every page as changed. In return the whole snapshot takes longer than its pause: 0.11-0.14 s, or 0.24-0.37 s on ext4.

Each prepared snapshot was compared with a `Full` one of the same moment: no page differed, though the guest had changed up to 29,030 of them meanwhile. Firecracker can also pause briefly from its second snapshot on, with a `Diff`, but the first one needs the long pause, and each `Diff` must be merged into it. The guest's reports go through its serial console, and a few got lost: a minimum near zero in the raw output is one of those.

### Python and Node.js services on Ubuntu

`tests/workload/run.py KERNEL IMAGE 25 BLOODVM FIRECRACKER`, with the image that `tests/workload/image.sh` builds: Ubuntu 24.04 in 512 MiB with 2 vCPUs, running a web service in Python with NumPy and one in Node.js. Files are on `tmpfs`. Every answer was checked, also those after a restore, and all were right. The numbers are the medians of [two rounds](results/2026-12-27-workload/x86_64.txt) of 25 runs, or 3 for the cold starts.

| Measure | BloodVM | Firecracker | |
| --- | --- | --- | --- |
| Longest a client waits for Python during a snapshot, copied ahead | 26, 32 ms | not available | 4-4.6x shorter than Firecracker's `Full` |
| The same with a `Full` snapshot | 62, 67 ms | 121, 123 ms | 1.8-2x shorter |
| Its size | 162 MiB | 512 MiB | 3.2x smaller |
| Cold start until Python answers | 1.17, 1.18 s | 1.12, 1.23 s | level |
| Cold start until Node.js answers | 1.14, 1.24 s | 1.18, 1.22 s | level |
| Restore until Python answers | 51, 55 ms | 49, 53 ms | level |
| Restore until Node.js answers | 69, 69 ms | 61, 69 ms | level, or 1.1x slower |

Without a snapshot a client waits 3-4 ms with either. Four earlier rounds, before a delay in the Python service was fixed, had Node.js come back 1.04 to 1.4x slower with BloodVM; they are not in the raw output. So BloodVM doesn't restore such a guest faster. What it makes shorter is the pause for the snapshot.

### Restore of small guests

The restore rows above give the range of the medians of 18 rounds of `tests/bench-restore.sh 30`. For the bare loop the ratio is the median of the rounds' ratios, and BloodVM had the lower median in 17 of the 18 at either size. 95th percentiles were 10-48 ms for BloodVM and 15-55 ms for Firecracker, Linux included. Six more rounds are not in the raw output: three were set aside because a test suite ran beside them, and in those 512 MiB was about level; three were a separate check of the first ones. With them it is 22 of 24 rounds at 128 MiB and 21 of 24 at 512 MiB.

With 32 requests at a time Firecracker's disk rate varied fourfold between rounds, so there is no result to give for that.

## arm64

Against the official Firecracker 1.19.0 binary, on 2026-12-26 with nothing else running. Both run in the same Linux guest, **nested on an M5 MacBook Air**, with seccomp on and taking turns. Bare-metal numbers will differ. Where a range is given, it is that of the rounds' medians. The raw output is in [results/2026-12-26](results/2026-12-26).

### Startup and restore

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

The first row is not work saved but work done earlier: BloodVM builds the VM while the API is quiet. It helps whoever configures a VM ahead of its start, and nobody else. The pause before `InstanceStart` also seems to slow Firecracker down on this machine, so part of the ratio may come from that.

### Memory

Private memory of each of ten monitors beside idle 128 MiB guests, six rounds. What one more VM costs is this and its guest's memory; the program's code, 2.1 MB for BloodVM, is shared.

| | BloodVM | Firecracker |
| --- | --- | --- |
| Without a stray huge page | 272 kB | 164 kB |
| With one | 2.3 MB | 2.2 MB |
| Processes that got one, where Linux hands them out freely (`transparent_hugepage/enabled` is `always`) | 9 of 60, between 0 and 7 of 10 per round | 52 of 60 |

So BloodVM takes less on average on such a host, and more where huge pages must be asked for (`madvise`).

A bare C program that makes only the KVM calls every monitor needs takes 0.9 ms from launch to the first guest instruction, so no monitor can be much faster than 1.4 ms at that on this machine.

A restored Linux takes some 400 page faults before it prints, and nested KVM makes each one slow. Without a working set, neither monitor controls that time.

### Snapshots of a Linux guest

`tests/bench-restore.sh 11` on nested arm64: a guest of 512 MiB with 112 MiB in use, files on `tmpfs` unless it says otherwise. Medians; the laptop was shared, so small differences mean nothing. [The raw output](results/2026-12-27-snapshots/bench-restore.txt) has the spread, and an older BloodVM.

| | BloodVM | with a working set | Firecracker 1.19 |
| --- | --- | --- | --- |
| Full snapshot to a new file, three rounds | 14-16 ms | | 44-47 ms |
| The same on ext4, four rounds | 25-99 ms | | 68-384 ms |
| Its size on disk | 112 MiB | | 512 MiB |
| Load until the API answers | 0.7 ms | 2.5 ms | 1.2 ms |
| The same from ext4 with a cold page cache | 1.8 ms | 21 ms | 3.6 ms |
| Load until the guest answers | 19 ms | 13 ms | 26 ms |
| The same from ext4 with a cold page cache | 31 ms | 32 ms | 42 ms |
| Resume 100 ms after the load until the guest answers | 28 ms | 18 ms | 30 ms |
| Then 800 runs of 2 or 3 scattered pages, a third written | 62 ms | 57 ms | 65 ms |
| The same, but on other pages than the list's | 62 ms | 61 ms | 62 ms |
| Then writing 16 MiB of old memory | 136 ms | 6.0 ms | 124 ms |
| Then writing 256 MiB of free memory | 229 ms | 115 ms | 2016 ms |
| Private memory of an idle clone | 0.5 MB | 27 MB | 2.8 MB |
| Shell guest of 128 MiB: load until it prints | 16 ms | 9 ms | 16 ms |

**The working set is the best case.** Except in the row that says otherwise, each clone repeats exactly the accesses the list was made from, page by page. Work whose pages change from request to request gains nothing for them and still pays for the list: in that row 5.8 MB of private memory instead of 3.2 MB. An idle clone has the whole list for nothing. The load answers later because dense blocks are copied first; the scattered pages no longer delay it: with a list of 255 pages in every 512, [the answer takes 0.8 to 0.9 ms instead of 24 to 25](results/2026-12-27-snapshots/resume-with-list.txt). A list is for clones that do the work it describes. [What else was tried](results/2026-12-27-snapshots/working-set-variants.txt) didn't pay.

On ext4 the times for a `Full` depend on what the disk was doing: in two of the four rounds BloodVM was the slower one, 95 against 68 ms and 99 against 92 ms.

### How long a busy VM stands still

`tests/live.sh 9`: a guest of 512 MiB that has filled 200 MiB and keeps writing to random pages of 64 MiB, with `track_dirty_pages` on. The guest itself reports the longest time it stood still, pauses during the copy included. Later ones are medians of nine snapshots of one VM, first ones are single measurements; ranges are those of three rates of writing, from none to as fast as it can. [Raw output](results/2026-12-27-live/arm64.txt).

| Longest standstill for a complete snapshot | BloodVM, copied ahead | BloodVM, `Full` | Firecracker, `Full` |
| --- | --- | --- | --- |
| First snapshot of the VM | 1.6-4.4 ms | 33-41 ms | 71-214 ms |
| Later ones | 1.9-2.1 ms | 31-32 ms | 52-54 ms |

Without any snapshot this guest already sees gaps of 1 to 8 ms here, so 2 ms is what the laptop does anyway.

### Device I/O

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

An exit costs far more nested than on bare metal, and most of these gains come from fewer exits, so expect smaller ones there. With PCI, Firecracker avoids the register accesses too.

### Device I/O behind PCI

`PCI=1 tests/bench-io.sh 7`, both monitors with `--enable-pci`: medians of seven boots each. The first column is from a run of its own, in which BloodVM with and without PCI took turns; the laptop was shared, so compare within a row only roughly. Raw output: [next to Firecracker](results/2026-12-31-pci/arm64-next-to-firecracker.txt), [next to virtio-mmio](results/2026-12-31-pci/arm64-next-to-mmio.txt).

| Measure | PCI against virtio-mmio, BloodVM | BloodVM, PCI | Firecracker, PCI | |
| --- | --- | --- | --- | --- |
| Read 4 KiB, one at a time | 94 against 120 us | 100 us | 97 us | level |
| Write 4 KiB, one at a time | 97 against 119 us | 99 us | 99 us | level |
| Read 4 KiB, 32 at a time | 215,000 against 166,000/s | 210,000/s | 138,000/s | 1.5x faster |
| Write 4 KiB, 32 at a time | 212,000 against 168,000/s | 213,000/s | 137,000/s | 1.6x faster |
| Read 1 MiB into contiguous memory | 130 against 148 us | 131 us | 128 us | level |
| Read 1 MiB into scattered pages | 196 against 272 us | 202 us | 1227 us | 6.1x faster |
| Vsock, first round trip on a connection | 282 against 408 us | 295 us | 234 us | 0.8x: slower |
| Vsock round trip | 104 against 150 us | 115 us | 111 us | level |
| Vsock connection from the guest | 177 against 221 us | 191 us | 218 us | 1.1x faster |
| Vsock connection from the host | 232 against 260 us | 323 us | 278 us | 0.9x: slower |
| Ping | 67 against 114 us | 70 us | 120 us | 1.7x faster |
| Smallest frames sent | 1,980,000 against 1,610,000/s | 1,630,000/s | 317,000/s | 5.2x faster |
| Smallest frames received | 1,780,000 against 1,460,000/s | 1,650,000/s | 1,510,000/s | 1.1x faster |

On the x86-64 machine above, BloodVM with PCI against itself without, in [five boots each](results/2026-12-31-pci/x86_64-next-to-mmio.txt): ping 17 against 53 us, a vsock round trip 39 against 49 us, reading 4 KiB 28 against 33 us and writing it 23 against 34 us. Large reads and the rate of small frames are level. [Next to Firecracker with PCI](results/2026-12-31-pci/x86_64-next-to-firecracker.txt) the machine was busy and rounds varied severalfold, so take these as rough: reading 4 KiB was level, a ping took 21 against 33 us, reading 1 MiB into scattered pages 0.35 against 1.5 ms, and BloodVM received fewer small frames, 351,000 against 484,000/s.

The likely reason for the difference to virtio-mmio: an interrupt from PCI needs no acknowledgement, which there still costs an exit to the kernel.
