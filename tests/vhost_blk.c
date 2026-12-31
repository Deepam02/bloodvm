/* A vhost-user backend for tests: vhost_blk SOCKET IMAGE [ro] [silent | rude].
 * It serves IMAGE as a disk to one monitor after another. `silent` takes
 * messages and never answers; `rude` hangs up at the first one. It knows just
 * what a disk of one queue needs, and dies loudly if anything is out of order. */
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#define need(ok, what) do { if (!(ok)) { printf("vhost_blk: %s (line %d)\n", what, __LINE__); fflush(stdout); exit(1); } } while (0)

enum { GET_FEATURES = 1, SET_FEATURES, SET_OWNER, SET_MEM_TABLE = 5, SET_VRING_NUM = 8, SET_VRING_ADDR, SET_VRING_BASE, GET_VRING_BASE,
       SET_VRING_KICK, SET_VRING_CALL, GET_PROTOCOL_FEATURES = 15, SET_PROTOCOL_FEATURES, SET_VRING_ENABLE = 18, GET_CONFIG = 24 };
#define F_RO (1ull << 5)
#define F_FLUSH (1ull << 9)
#define F_EVENT_IDX (1ull << 29)
#define F_PROTOCOL (1ull << 30)
#define F_VERSION_1 (1ull << 32)
#define P_CONFIG (1ull << 9)

struct message {
    uint32_t request, flags, size;
    union {
        uint64_t number;
        struct { uint32_t index, num; } state;
        struct { uint32_t index, flags; uint64_t desc, used, avail, log; } address;
        struct { uint32_t count, pad; struct { uint64_t guest, size, user, offset; } region[8]; } memory;
        struct { uint32_t offset, size, flags; uint8_t bytes[256]; } config;
        uint8_t raw[512];
    };
} __attribute__((packed));

struct desc { uint64_t at; uint32_t len; uint16_t flags, next; };
static struct { uint64_t guest, size, user; char *here; } region[8];
static int regions, image, read_only;
static uint64_t features;
static struct { uint16_t size, seen, done; int kick, call, on; struct desc *desc; volatile uint16_t *avail, *used; } ring;
static long served, flushes;

static void *place(uint64_t at, uint64_t len, int guest) {
    for (int i = 0; i < regions; i++) {
        uint64_t base = guest ? region[i].guest : region[i].user;
        if (at >= base && at - base < region[i].size) {
            need(len <= region[i].size - (at - base), "a buffer leaves its region");
            return region[i].here + (at - base);
        }
    }
    need(0, "an address outside every region");
    return NULL;
}

static void forget(void) {
    for (int i = 0; i < regions; i++) munmap(region[i].here, region[i].size);
    regions = 0;
    if (ring.kick >= 0) close(ring.kick);
    if (ring.call >= 0) close(ring.call);
    ring.kick = ring.call = -1;
    ring.on = 0;
}

static uint32_t carry_out(uint16_t head) {
    struct desc *d = &ring.desc[head % ring.size];
    struct { uint32_t type, pad; uint64_t sector; } *header = place(d->at, 16, 1);
    uint64_t offset = header->sector * 512;
    uint32_t type = header->type, wrote = 0;
    uint8_t status = 0;
    for (int links = 0; d->flags & 1; links++) {
        need(links < ring.size, "a chain without end");
        d = &ring.desc[d->next % ring.size];
        char *data = place(d->at, d->len, 1);
        if (!(d->flags & 1)) {
            need(d->flags & 2 && d->len == 1, "no room for the status");
            if (type == 4) { status = fsync(image) != 0; flushes++; } else if (type > 1 && type != 8) status = 2;
            *data = status;
            return wrote + 1;
        }
        if (type == 0) { if (pread(image, data, d->len, offset) != (ssize_t)d->len) status = 1; wrote += d->len; }
        else if (type == 1) { if (read_only || pwrite(image, data, d->len, offset) != (ssize_t)d->len) status = 1; }
        else if (type == 8) { strncpy(data, "vhost-test", d->len); wrote += d->len; }
        offset += d->len;
    }
    need(0, "a request without a status");
    return 0;
}

static void serve(void) {
    volatile uint16_t *avail = ring.avail, *used = ring.used;
    uint16_t *used_event = (uint16_t *)&avail[2 + ring.size], *avail_event = (uint16_t *)&used[2 + 4 * ring.size];
    uint16_t before = ring.done;
    for (;;) {
        while (ring.seen != __atomic_load_n(&avail[1], __ATOMIC_ACQUIRE)) {
            uint16_t head = avail[2 + ring.seen++ % ring.size];
            volatile uint32_t *slot = (volatile uint32_t *)&used[2 + 4 * (ring.done % ring.size)];
            slot[1] = carry_out(head);
            slot[0] = head;
            __atomic_store_n(&used[1], ++ring.done, __ATOMIC_RELEASE);
            served++;
        }
        if (features & F_EVENT_IDX) *avail_event = ring.seen;
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
        if (ring.seen == __atomic_load_n(&avail[1], __ATOMIC_ACQUIRE)) break;
    }
    int wanted = features & F_EVENT_IDX ? (uint16_t)(ring.done - *used_event - 1) < (uint16_t)(ring.done - before) : ring.done != before && !(avail[0] & 1);
    uint64_t one = 1;
    if (wanted) need(write(ring.call, &one, 8) == 8, "interrupting");
}

/* Returns 0 when the monitor has hung up. */
static int listen_to(int peer, int silent) {
    struct message m;
    char control[CMSG_SPACE(8 * sizeof(int))];
    struct iovec body = {&m, 12};
    struct msghdr header = {.msg_iov = &body, .msg_iovlen = 1, .msg_control = control, .msg_controllen = sizeof control};
    ssize_t got = recvmsg(peer, &header, MSG_WAITALL);
    if (got <= 0) return 0;
    need(got == 12 && (m.flags & 3) == 1 && m.size <= sizeof m.raw, "a broken header");
    need(!m.size || recv(peer, m.raw, m.size, MSG_WAITALL) == m.size, "a broken body");
    int fds[8], count = 0;
    struct cmsghdr *c = CMSG_FIRSTHDR(&header);
    if (c) { count = (c->cmsg_len - CMSG_LEN(0)) / sizeof(int); memcpy(fds, CMSG_DATA(c), count * sizeof(int)); }
    if (silent) return 1;
    int answer = 0;
    struct stat st;
    switch (m.request) {
    case SET_OWNER: case SET_PROTOCOL_FEATURES: break;
    case GET_FEATURES: m.number = F_VERSION_1 | F_EVENT_IDX | F_PROTOCOL | F_FLUSH | (read_only ? F_RO : 0); m.size = 8; answer = 1; break;
    case GET_PROTOCOL_FEATURES: m.number = P_CONFIG | 1; m.size = 8; answer = 1; break;
    case SET_FEATURES: features = m.number; break;
    case GET_CONFIG:
        need(m.size == 12 + 60 && m.config.offset == 0 && m.config.size == 60 && fstat(image, &st) == 0, "a question for another device");
        memset(m.config.bytes, 0, 60);
        *(uint64_t *)m.config.bytes = st.st_size / 512;
        answer = 1;
        break;
    case SET_MEM_TABLE:
        need(count == (int)m.memory.count && count <= 8 && !regions, "memory without its files");
        for (; regions < count; regions++) {
            struct stat file;
            typeof(region[0]) *r = &region[regions];
            uint64_t offset = m.memory.region[regions].offset;
            r->guest = m.memory.region[regions].guest; r->size = m.memory.region[regions].size; r->user = m.memory.region[regions].user;
            need(fstat(fds[regions], &file) == 0 && offset + r->size <= (uint64_t)file.st_size, "a region past the end of its file");
            r->here = mmap(NULL, r->size, PROT_READ | PROT_WRITE, MAP_SHARED, fds[regions], offset);
            need(r->here != MAP_FAILED, "mapping guest memory");
            close(fds[regions]);
        }
        break;
    case SET_VRING_NUM: ring.size = m.state.num; break;
    case SET_VRING_ADDR:
        ring.desc = place(m.address.desc, 16 * ring.size, 0);
        ring.avail = place(m.address.avail, 6 + 2 * ring.size, 0);
        ring.used = place(m.address.used, 6 + 8 * ring.size, 0);
        break;
    case SET_VRING_BASE: ring.seen = ring.done = m.state.num; break;
    case SET_VRING_KICK: need(count == 1, "no kick"); ring.kick = fds[0]; break;
    case SET_VRING_CALL: need(count == 1, "no call"); ring.call = fds[0]; break;
    case SET_VRING_ENABLE:
        ring.on = m.state.num;
        printf("vhost_blk: started with features %llx and %d regions\n", (unsigned long long)features, regions);
        break;
    case GET_VRING_BASE:
        printf("vhost_blk: stopped\n");
        m.state.num = ring.seen;
        m.size = 8;
        forget();
        answer = 1;
        break;
    default: need(0, "an unknown message");
    }
    fflush(stdout);
    if (answer) { m.flags = 1 | 4; need(write(peer, &m, 12 + m.size) == 12 + m.size, "answering"); }
    return 1;
}

int main(int argc, char **argv) {
    need(argc >= 3, "usage: vhost_blk SOCKET IMAGE [ro] [silent | rude]");
    int silent = 0, rude = 0;
    for (int i = 3; i < argc; i++) { read_only |= !strcmp(argv[i], "ro"); silent |= !strcmp(argv[i], "silent"); rude |= !strcmp(argv[i], "rude"); }
    image = open(argv[2], read_only ? O_RDONLY : O_RDWR);
    need(image >= 0, "no image");
    int listener = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un at = {.sun_family = AF_UNIX};
    strncpy(at.sun_path, argv[1], sizeof at.sun_path - 1);
    unlink(argv[1]);
    need(bind(listener, (void *)&at, sizeof at) == 0 && listen(listener, 4) == 0, "listening");
    ring.kick = ring.call = -1;
    for (;;) {
        int peer = accept(listener, NULL, NULL);
        if (rude) { char byte; recv(peer, &byte, 1, 0); close(peer); continue; }
        for (;;) {
            struct pollfd wait[2] = {{peer, POLLIN, 0}, {ring.on ? ring.kick : -1, POLLIN, 0}};
            poll(wait, 2, -1);
            uint64_t kicks;
            if (wait[1].revents && read(ring.kick, &kicks, 8) == 8) serve();
            if (wait[0].revents && !listen_to(peer, silent)) break;
        }
        printf("vhost_blk: the monitor is gone after %ld requests, %ld of them flushes\n", served, flushes);
        fflush(stdout);
        forget();
        close(peer);
        served = flushes = 0;
    }
}
