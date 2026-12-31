// Init of a guest that describes the processor it sees, and powers off. One line
// for each answer: "cpuid CPU LEAF INDEX EAX EBX ECX EDX" and "msr CPU INDEX VALUE"
// on x86-64, "reg CPU NAME VALUE" and "file PATH CONTENTS" on arm64. With the
// argument "again" it never stops describing, and tells after each time for how
// long the host kept it waiting.
#define _GNU_SOURCE
#ifdef __x86_64__
#include <cpuid.h>
#endif
#include <fcntl.h>
#include <ftw.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <sys/klog.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef __x86_64__
static void leaf(int cpu, unsigned function) {
    unsigned last[4] = {0};
    // Where the index doesn't matter, every answer is the same.
    for (unsigned index = 0; index < 64; index++) {
        unsigned r[4];
        __cpuid_count(function, index, r[0], r[1], r[2], r[3]);
        if (index == 0 || memcmp(r, last, sizeof r)) printf("cpuid %d %x %x %x %x %x %x\n", cpu, function, index, r[0], r[1], r[2], r[3]);
        memcpy(last, r, sizeof r);
    }
}

static void msrs(int cpu, int file, long first, long count) {
    for (long index = first; index < first + count; index++) {
        unsigned long value;
        if (pread(file, &value, 8, index) == 8) printf("msr %d %lx %lx\n", cpu, index, value);
    }
}

static void describe(int cpu) {
    for (unsigned base = 0; base <= 0x80000000; base += 0x40000000) {
        unsigned r[4];
        __cpuid(base, r[0], r[1], r[2], r[3]);
        // Beyond the last leaf there may be something too.
        for (unsigned f = base; f <= (r[0] < base ? base : r[0]) + 2; f++) leaf(cpu, f);
    }
    char path[32];
    sprintf(path, "/dev/cpu/%d/msr", cpu);
    int file = open(path, O_RDONLY);
    if (file < 0) printf("no registers of CPU %d\n", cpu);
    msrs(cpu, file, 0, 0x1000);
    msrs(cpu, file, 0x4b564d00, 0x10);
    msrs(cpu, file, 0xc0000000, 0x400);
    msrs(cpu, file, 0xc0010000, 0x400);
    close(file);
}

static void describe_all(void) {}
#else
// Linux lets programs read these, less what it hides itself.
#define SHOW(name) do { unsigned long v; __asm__("mrs %0, " #name : "=r"(v)); printf("reg %d " #name " %lx\n", cpu, v); } while (0)
static void describe(int cpu) {
    SHOW(MIDR_EL1); SHOW(MPIDR_EL1); SHOW(REVIDR_EL1); SHOW(CTR_EL0); SHOW(DCZID_EL0);
    SHOW(ID_AA64PFR0_EL1); SHOW(ID_AA64PFR1_EL1); SHOW(ID_AA64ISAR0_EL1); SHOW(ID_AA64ISAR1_EL1); SHOW(S3_0_C0_C6_2);
    SHOW(ID_AA64MMFR0_EL1); SHOW(ID_AA64MMFR1_EL1); SHOW(ID_AA64MMFR2_EL1); SHOW(ID_AA64DFR0_EL1);
}

static int show_file(const char *path, const struct stat *s, int kind, struct FTW *where) {
    (void)s; (void)where;
    if (kind != FTW_F || strstr(path, "/uevent")) return 0;
    unsigned char text[256];
    int file = open(path, O_RDONLY);
    long size = file < 0 ? -1 : read(file, text, sizeof text);
    close(file);
    printf("file %s ", path);
    for (long i = 0; i < size; i++) printf("%02x", text[i]);
    printf(".\n");
    return 0;
}

static void describe_all(void) {
    nftw("/proc/device-tree/cpus", show_file, 8, FTW_PHYS);
    for (int cpu = 0; cpu < 2; cpu++) {
        char path[64];
        sprintf(path, "/sys/devices/system/cpu/cpu%d/cache", cpu);
        nftw(path, show_file, 8, FTW_PHYS);
    }
    // Whether the guest accounts for the time the host takes from it.
    static char log[1 << 18];
    int size = klogctl(3, log, sizeof log - 1);
    log[size < 0 ? 0 : size] = 0;
    printf("file steal %s\n", strstr(log, "stolen time PV") ? "on" : "off");
}
#endif

static void run_on(int cpu) {
    cpu_set_t only;
    CPU_ZERO(&only);
    CPU_SET(cpu, &only);
    if (sched_setaffinity(0, sizeof only, &only)) printf("no way to CPU %d\n", cpu);
}

static void describe_cpus(long cpus) {
    for (int cpu = 0; cpu < cpus; cpu++) {
        run_on(cpu);
        describe(cpu);
    }
    describe_all();
    printf("described %ld CPUs\n", cpus);
    fflush(stdout);
}

static long stolen(void) {
    long ticks = -1;
    FILE *file = fopen("/proc/stat", "r");
    if (!file || fscanf(file, "cpu %*d %*d %*d %*d %*d %*d %*d %ld", &ticks) != 1) printf("no /proc/stat\n");
    if (file) fclose(file);
    return ticks;
}

int main(int count, char **words) {
    static char out[1 << 20];
    setvbuf(stdout, out, _IOFBF, sizeof out);
    mkdir("/proc", 0755);
    mkdir("/sys", 0755);
    mount("dev", "/dev", "devtmpfs", 0, 0);
    mount("proc", "/proc", "proc", 0, 0);
    mount("sys", "/sys", "sysfs", 0, 0);
    long cpus = sysconf(_SC_NPROCESSORS_ONLN);
    if (count > 1 && !strcmp(words[1], "again")) {
        for (;;) {
            describe_cpus(cpus);
            printf("stolen %ld\n", stolen());
            fflush(stdout);
            time_t end = time(0) + 2;
            while (time(0) < end);
        }
    }
    describe_cpus(cpus);
    reboot(RB_AUTOBOOT);
}
