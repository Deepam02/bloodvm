/* A memory backend for tests: uffd_handler SOCKET MEMORY_FILE.
 * It is the peer Firecracker documents for `mem_backend`. It gets the memory
 * layout over SOCKET, with a userfaultfd, the file of shared memory, or both, in
 * this order. With a userfaultfd it copies pages in from MEMORY_FILE as they are
 * touched. Memory that the guest gave back since comes back as zeroes. When the
 * monitor is gone it prints what it did. */
#include <errno.h>
#include <fcntl.h>
#include <linux/userfaultfd.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

static void need(int ok, const char *what) { if (!ok) { perror(what); exit(1); } }

int main(int argc, char **argv) {
    need(argc == 3, "usage: uffd_handler SOCKET MEMORY_FILE");
    int file = open(argv[2], O_RDONLY);
    struct stat st;
    need(file >= 0 && fstat(file, &st) == 0, argv[2]);
    char *memory = st.st_size ? mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE, file, 0) : NULL;
    need(memory != MAP_FAILED, "mmap");

    int listener = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un at = {.sun_family = AF_UNIX};
    strncpy(at.sun_path, argv[1], sizeof at.sun_path - 1);
    need(bind(listener, (void *)&at, sizeof at) == 0 && listen(listener, 1) == 0, "listen");
    int peer = accept(listener, NULL, NULL);

    char text[1024] = {0};
    char control[CMSG_SPACE(2 * sizeof(int))];
    struct iovec body = {text, sizeof text - 1};
    struct msghdr message = {.msg_iov = &body, .msg_iovlen = 1, .msg_control = control, .msg_controllen = sizeof control};
    need(recvmsg(peer, &message, 0) > 0 && CMSG_FIRSTHDR(&message), "recvmsg");
    int *got = (int *)CMSG_DATA(CMSG_FIRSTHDR(&message)), n = (CMSG_FIRSTHDR(&message)->cmsg_len - CMSG_LEN(0)) / sizeof(int);
    /* Only the file has a size. */
    struct stat last;
    need((n == 1 || n == 2) && fstat(got[n - 1], &last) == 0, "descriptors");
    int shared = last.st_size ? got[n - 1] : -1, uffd = n == 2 || shared < 0 ? got[0] : -1;
    need(n == 1 || shared >= 0, "a second descriptor that isn't a file");
    struct { unsigned long base, size, offset, page; } regions[4], *r;
    int count = 0;
    for (char *at = text; count < 4 && (at = strchr(at, '{')); at++, count++) {
        r = &regions[count];
        need(sscanf(at, "{\"base_host_virt_addr\":%lu,\"size\":%lu,\"offset\":%lu,\"page_size\":%lu", &r->base, &r->size, &r->offset, &r->page) == 4, text);
    }

    /* One byte per page of the file: whether the guest gave it back. */
    char *gone = calloc(st.st_size / 4096 + 1, 1), *zeroes = calloc(1, 2 << 20);
    long served = 0, zeroed = 0, removed = 0, events = 0;
    need(shared < 0 || last.st_size == (long)(regions[count - 1].offset + regions[count - 1].size), "the file's size");
    printf("uffd_handler: %d regions, pages of %lu bytes, %d descriptors, shared file %d\n", count, regions[0].page, n, shared);
    fflush(stdout);
    /* The kernel copies nothing while it has news of removed memory, as from a
     * balloon, that nobody read. So faults wait here until all is read. */
    unsigned long faults[64];
    int waiting = 0;
    struct pollfd wait[2] = {{uffd, POLLIN, 0}, {peer, POLLIN, 0}};
    while (poll(wait, 2, waiting ? 0 : -1) >= 0 && !wait[1].revents) {
        struct uffd_msg event = {0};
        if (wait[0].revents && read(uffd, &event, sizeof event) != sizeof event) event.event = 0;
        if (event.event == UFFD_EVENT_PAGEFAULT) {
            need(waiting < 64, "too many faults at once");
            faults[waiting++] = event.arg.pagefault.address;
        } else if (event.event == UFFD_EVENT_REMOVE) {
            unsigned long from = event.arg.remove.start, to = event.arg.remove.end;
            for (r = regions; from < r->base || from - r->base >= r->size;) need(++r < regions + count, "removed outside every region");
            need(to > from && to - r->base <= r->size && (from | to) % r->page == 0, "a broken range was removed");
            memset(gone + (r->offset + from - r->base) / 4096, 1, (to - from) / 4096);
            removed += (to - from) / 4096;
            events++;
        }
        for (int i = waiting; i-- > 0;) {
            unsigned long at = faults[i];
            for (r = regions; at < r->base || at - r->base >= r->size;) need(++r < regions + count, "a fault outside every region");
            unsigned long start = at & ~(r->page - 1);
            unsigned long offset = r->offset + (start - r->base);
            int empty = gone[offset / 4096];
            struct uffdio_copy copy = {.dst = start, .src = (unsigned long)(empty ? zeroes : memory + offset), .len = r->page};
            if (ioctl(uffd, UFFDIO_COPY, &copy) == 0) empty ? zeroed++ : served++;
            else if (errno == EAGAIN) continue;
            faults[i] = faults[--waiting];
        }
    }
    printf("uffd_handler: served %ld pages and %ld empty ones, heard of %ld small pages removed in %ld events\n", served, zeroed, removed, events);
    return 0;
}
