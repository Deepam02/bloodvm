// Compares how fast monitors restore a snapshot: the time from sending PUT
// /snapshot/load with resume_vm until the guest's first byte comes out.
// Each monitor makes its own snapshot of a guest that prints byte 1 forever;
// then they take turns. Usage: restore RUNS MIB CONFIG_JSON SETTLE_MS MONITOR...
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e6 + t.tv_nsec / 1e3; }
static int by_size(const void *a, const void *b) { double d = *(double *)a - *(double *)b; return (d > 0) - (d < 0); }

static void need(int ok, const char *what) { if (!ok) { fprintf(stderr, "error: %s\n", what); exit(1); } }

static void ask(int s, const char *method, const char *path, const char *body) {
    char text[2048];
    int n = snprintf(text, sizeof text, "%s %s HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: %zu\r\n\r\n%s", method, path, strlen(body), body);
    need(write(s, text, n) == n, "write");
}

struct run { pid_t pid; int api, out; };

static struct run launch(const char *monitor) {
    int out[2];
    need(!pipe(out), "pipe");
    unlink("/tmp/s");
    pid_t pid = fork();
    if (!pid) {
        int null = open("/dev/null", O_RDWR);
        dup2(null, 0); dup2(out[1], 1); dup2(null, 2);
        close(out[0]); close(out[1]);
        execlp(monitor, monitor, "--api-sock", "/tmp/s", (char *)0);
        _exit(127);
    }
    close(out[1]);
    struct sockaddr_un at = {AF_UNIX, "/tmp/s"};
    int s = socket(AF_UNIX, SOCK_STREAM, 0), k = 0;
    while (connect(s, (void *)&at, sizeof at) && k++ < 20000) usleep(50);
    need(k < 20000, "no API socket");
    return (struct run){pid, s, out[0]};
}

static void end(struct run r) { kill(r.pid, SIGKILL); waitpid(r.pid, 0, 0); close(r.api); close(r.out); }

static int prints(struct run r) {
    struct pollfd wait = {r.out, POLLIN, 0};
    char text[4096];
    ssize_t n;
    while (poll(&wait, 1, 10000) == 1 && (n = read(r.out, text, sizeof text)) > 0)
        if (memchr(text, 1, n)) return 1;
    return 0;
}

// Reads what the guest prints meanwhile: a full pipe would stop the monitor.
static void answer(struct run r) {
    char text[4096];
    struct pollfd wait[] = {{r.api, POLLIN, 0}, {r.out, POLLIN, 0}};
    while (poll(wait, 2, 10000) > 0 && !wait[0].revents) need(read(r.out, text, sizeof text) > 0, "the monitor ended");
    need(wait[0].revents, "no answer");
    ssize_t n = read(r.api, text, sizeof text - 1);
    text[n > 0 ? n : 0] = 0;
    need(strstr(text, " 204") != 0, text);
}

int main(int argc, char **argv) {
    int runs = atoi(argv[1]), mib = atoi(argv[2]), settle = atoi(argv[4]), count = argc - 5;
    char body[1024];
    for (int m = 0; m < count; m++) {
        const char *name = argv[5 + m];
        struct run r = launch(name);
        snprintf(body, sizeof body, "{\"vcpu_count\":1,\"mem_size_mib\":%d}", mib);
        ask(r.api, "PUT", "/machine-config", body); answer(r);
        ask(r.api, "PUT", "/boot-source", argv[3]); answer(r);
        ask(r.api, "PUT", "/actions", "{\"action_type\":\"InstanceStart\"}"); answer(r);
        need(prints(r), "the guest never printed");
        // Past the start-up work.
        for (double until = now() + 300e3; now() < until;) prints(r);
        ask(r.api, "PATCH", "/vm", "{\"state\":\"Paused\"}"); answer(r);
        snprintf(body, sizeof body, "{\"snapshot_path\":\"/tmp/%s.state\",\"mem_file_path\":\"/tmp/%s.memory\"}", name, name);
        ask(r.api, "PUT", "/snapshot/create", body); answer(r);
        end(r);
    }
    double *took = malloc(count * runs * sizeof *took);
    for (int i = 0; i < runs; i++)
        for (int k = 0; k < count; k++) {
            int m = (i + k) % count;  // Neither always goes first.
            struct run r = launch(argv[5 + m]);
            usleep(settle * 1000);
            snprintf(body, sizeof body, "{\"snapshot_path\":\"/tmp/%s.state\",\"mem_backend\":{\"backend_path\":\"/tmp/%s.memory\",\"backend_type\":\"File\"},\"resume_vm\":true}", argv[5 + m], argv[5 + m]);
            double start = now();
            ask(r.api, "PUT", "/snapshot/load", body);
            need(prints(r), "a restored guest never printed");
            took[m * runs + i] = now() - start;
            end(r);
        }
    for (int m = 0; m < count; m++) {
        double *t = took + m * runs;
        qsort(t, runs, sizeof *t, by_size);
        printf("restore %d MiB %s: min %.0f median %.0f p95 %.0f us, %d runs\n", mib, argv[5 + m], t[0], t[runs / 2], t[runs * 95 / 100], runs);
    }
}
