// Init of the guest behind tests/flush.sh, which has one CPU and one disk.
//
//   MODE=freeze  how long the CPU stands still, and how late a timer is, while
//                another process writes MIB of data and flushes it, over and over
//   MODE=load    the same without measuring: says "count N" after each flush
//   MODE=ring    drives the disk by hand, to reset it while it flushes. With
//                SLOW=1 a flush of new data takes 100 ms, and the last sectors
//                fail to be written
#define _GNU_SOURCE
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/wait.h>
#include <linux/fs.h>
#include <time.h>
#include <unistd.h>

enum { PAGE = 4096, MAX = 1 << 16, PHASE_US = 2000000 };

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e6 + t.tv_nsec / 1e3; }
static int by_size(const void *a, const void *b) { double d = *(double *)a - *(double *)b; return (d > 0) - (d < 0); }
static long setting(const char *name) { const char *v = getenv(name); return v ? atol(v) : 0; }
static void need(int ok, const char *what) { if (!ok) { printf("not ok %s: %m\n", what); reboot(RB_AUTOBOOT); } }
static void check(const char *name, int ok) { printf("%s %s\n", ok ? "ok" : "not ok", name); }

// ---- Writing and flushing

static struct { volatile long n; double took[MAX]; } *flushes;

static void write_and_flush(void) {
  long size = setting("MIB") << 20;
  if (!size) size = PAGE;
  char *data = aligned_alloc(PAGE, size), *back = aligned_alloc(PAGE, PAGE);
  int disk = open("/dev/vda", O_RDWR), direct = open("/dev/vda", O_RDONLY | O_DIRECT);
  need(disk >= 0 && direct >= 0, "/dev/vda");
  for (long i = 1;; i++) {
    memset(data, i, size);
    need(pwrite(disk, data, size, 0) == size, "write");
    double start = now();
    need(!fsync(disk), "fsync");
    if (flushes->n < MAX) flushes->took[flushes->n++] = now() - start;
    if (strcmp(getenv("MODE"), "load")) continue;
    need(pread(direct, back, PAGE, 0) == PAGE, "read");
    if (setting("VERIFY") && memcmp(data, back, PAGE)) printf("not ok data-read-back\n");
    printf("count %ld\n", i);
  }
}

static void report(const char *what, double worst, double usual) {
  long n = flushes->n;
  qsort(flushes->took, n, sizeof(double), by_size);
  printf("flush %s %.0f %.0f %ld %.0f\n", what, worst, usual, n, n ? flushes->took[n / 2] : 0);
  flushes->n = 0;
}

static void freeze(void) {
  static double late[MAX];
  pid_t writer = fork();
  if (!writer) write_and_flush();
  usleep(300000);
  flushes->n = 0;
  double worst = 0, stood = 0, last = now(), end = last + PHASE_US;
  while (last < end) {
    double at = now();
    if (at - last > worst) worst = at - last;
    if (at - last > 1000) stood += at - last;
    last = at;
  }
  report("spin", worst, stood);
  // Ahead of everything else, so that only the machine makes it late.
  sched_setscheduler(0, SCHED_FIFO, &(struct sched_param){1});
  int n = 0;
  struct timespec due;
  clock_gettime(CLOCK_MONOTONIC, &due);
  for (end = now() + PHASE_US; now() < end && n < MAX;) {
    if ((due.tv_nsec += 1000000) >= 1000000000) { due.tv_nsec -= 1000000000; due.tv_sec++; }
    clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &due, 0);
    late[n++] = now() - (due.tv_sec * 1e6 + due.tv_nsec / 1e3);
    if (late[n - 1] > 1000) clock_gettime(CLOCK_MONOTONIC, &due);
  }
  qsort(late, n, sizeof *late, by_size);
  report("timer", late[n - 1], late[n / 2]);
  // A reboot under its requests would fail them.
  kill(writer, SIGKILL);
  waitpid(writer, 0, 0);
}

// ---- The disk by hand

#ifdef __x86_64__
enum { VIRTIO = 0xc0001000 };
#else
enum { VIRTIO = 0x40004000 };
#endif
enum { STATUS = 0x70, NOTIFY = 0x50, NEEDS_RESET = 0x40, SIZE = 8, IN = 0, OUT = 1, FLUSH = 4 };

struct ring {
  struct { uint64_t at; uint32_t len; uint16_t flags, next; } desc[SIZE];
  struct { uint16_t flags, idx, ring[SIZE]; } avail;
  _Alignas(8) struct { uint16_t flags, idx; struct { uint32_t id, len; } ring[SIZE]; } used;
  struct { uint32_t kind, _; uint64_t sector; } header[SIZE];
  uint8_t status[SIZE];
};
static volatile uint8_t *regs;
static volatile struct ring *ring;
static uint8_t *data; // a page, so that no write has to read first
static uint64_t ring_at, data_at;

static void set(int reg, uint32_t v) { __sync_synchronize(); *(volatile uint32_t *)(regs + reg) = v; }
static uint32_t get(int reg) { return *(volatile uint32_t *)(regs + reg); }

static uint64_t physical(void *page) {
  uint64_t entry = 0;
  int map = open("/proc/self/pagemap", O_RDONLY);
  need(pread(map, &entry, 8, (uintptr_t)page / PAGE * 8) == 8 && entry >> 63, "pagemap");
  close(map);
  return (entry & ((1ull << 55) - 1)) * PAGE;
}

static void set_up(void) {
  set(STATUS, 0);
  memset((void *)ring, 0, sizeof *ring);
  memset((void *)ring->status, 0xee, SIZE);
  ring->avail.flags = 1; // no interrupts
  set(STATUS, 3);
  set(0x24, 0); set(0x20, 1 << 9); // VIRTIO_BLK_F_FLUSH
  set(0x24, 1); set(0x20, 1);
  set(STATUS, 11);
  set(0x30, 0); set(0x38, SIZE);
  uint64_t at[] = {ring_at, ring_at + offsetof(struct ring, avail), ring_at + offsetof(struct ring, used)};
  for (int i = 0; i < 3; i++) { set(0x80 + i * 16, at[i]); set(0x84 + i * 16, at[i] >> 32); }
  set(0x44, 1);
  set(STATUS, 15);
}

static void offer(int head) {
  ring->avail.ring[ring->avail.idx % SIZE] = head;
  __sync_synchronize();
  ring->avail.idx++;
  set(NOTIFY, 0);
}

// Queues a request that starts at descriptor `d` and takes two, or three with data.
static void ask(int d, int kind, uint64_t sector) {
  int first = d;
  ring->header[d].kind = kind; ring->header[d].sector = sector;
  ring->desc[d] = (typeof(ring->desc[0])){ring_at + offsetof(struct ring, header) + d * 16, 16, 1, d + 1};
  if (kind != FLUSH) { d++; ring->desc[d] = (typeof(ring->desc[0])){data_at, PAGE, kind == IN ? 3 : 1, d + 1}; }
  d++;
  ring->desc[d] = (typeof(ring->desc[0])){ring_at + offsetof(struct ring, status) + first, 1, 2, 0};
  offer(first);
}

static int answered(int count, int ms) {
  for (double end = now() + ms * 1e3; now() < end; usleep(200)) { __sync_synchronize(); if (ring->used.idx == count) return 1; }
  return 0;
}

// Leaves a flush under way: descriptors 0 to 2 are free again, 3 and 4 aren't.
static void begin_flush(void) {
  int before = ring->used.idx;
  data[0]++;
  for (int i = 0; i < 64; i++) { ask(0, OUT, i * 256); need(answered(before + i + 1, 1000), "a write"); }
  ask(3, FLUSH, 0);
}

static void by_hand(void) {
  int slow = setting("SLOW"), fd = open("/sys/bus/virtio/drivers/virtio_blk/unbind", O_WRONLY);
  need(write(fd, "virtio0", 7) == 7, "unbind");
  regs = mmap(0, PAGE, PROT_READ | PROT_WRITE, MAP_SHARED, open("/dev/mem", O_RDWR | O_SYNC), VIRTIO);
  need(regs != MAP_FAILED && get(0) == 0x74726976, "registers");
  char *pages = mmap(0, 2 * PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_LOCKED, -1, 0);
  memset(pages, 1, 2 * PAGE);
  ring = (void *)pages; data = (void *)(pages + PAGE);
  ring_at = physical(pages); data_at = physical(pages + PAGE);

  set_up();
  begin_flush();
  double start = now();
  int early = ring->used.idx != 64;
  if (slow) check("flush-under-way", !early);
  ask(5, IN, 0);
  if (!early) check("read-overtakes-flush", answered(65, 50) && ring->used.ring[0].id == 5 && ring->status[5] == 0 && ring->status[3] == 0xee);
  check("flush-is-answered", answered(66, 5000) && ring->status[3] == 0 && ring->used.ring[early ? 0 : 1].id == 3);
  if (slow) check("flush-is-not-answered-early", now() - start > 80000);

  // A reset forgets the flush. The device must not touch the old queue again.
  begin_flush();
  start = now();
  set(STATUS, 0);
  double took = now() - start;
  memset((void *)&ring->used, 0xaa, sizeof ring->used);
  memset((void *)ring->status, 0xaa, SIZE);
  if (slow) check("reset-does-not-wait", took < 50000);
  usleep(400000);
  __sync_synchronize();
  int untouched = 1;
  for (unsigned i = 0; i < sizeof ring->used; i++) untouched &= ((volatile uint8_t *)&ring->used)[i] == 0xaa;
  for (int i = 0; i < SIZE; i++) untouched &= ring->status[i] == 0xaa;
  check("reset-leaves-the-queue-alone", untouched);

  // A driver that comes back at once gets answers to its own requests only.
  for (int i = 0; i < 20; i++) {
    set_up(); begin_flush(); set_up();
    data[1]++;
    ask(0, OUT, 0); need(answered(1, 1000), "a write after a reset");
    start = now();
    ask(3, FLUSH, 0); ask(5, FLUSH, 0);
    int fine = answered(3, 5000) && ring->status[3] == 0 && ring->status[5] == 0 && ring->used.ring[1].id == 3 && ring->used.ring[2].id == 5;
    if (slow) fine &= now() - start > 80000;
    if (i == 19 || !fine) { usleep(200000); check("flush-after-reset-under-way", fine && ring->used.idx == 3); }
    if (!fine) break;
  }

  // More flushes than the queue holds, none of them answered.
  if (slow) {
    set_up(); begin_flush();
    for (int i = 0; i < SIZE + 1; i++) offer(3);
    check("too-many-flushes-stop-the-disk", get(STATUS) & NEEDS_RESET);
    set_up();
    uint64_t sectors = *(volatile uint32_t *)(regs + 0x100);
    ask(0, OUT, sectors - 8); need(answered(1, 1000), "a write that will fail");
    ask(3, FLUSH, 0);
    check("failed-flush-is-an-error", answered(2, 5000) && ring->status[3] == 1);
    ask(3, FLUSH, 0);
    check("flush-after-a-failed-one", answered(3, 5000) && ring->status[3] == 0);
  }
  set_up(); begin_flush();
}

int main(void) {
  mount("dev", "/dev", "devtmpfs", 0, ""); mount("proc", "/proc", "proc", 0, ""); mount("sys", "/sys", "sysfs", 0, "");
  setvbuf(stdout, 0, _IOLBF, 0);
  flushes = mmap(0, sizeof *flushes, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
  const char *mode = getenv("MODE");
  if (!strcmp(mode, "freeze")) freeze();
  if (!strcmp(mode, "load")) write_and_flush();
  if (!strcmp(mode, "ring")) by_hand();
  printf("guest done\n");
  reboot(RB_AUTOBOOT);
}
