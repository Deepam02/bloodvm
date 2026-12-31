/* pages FILE: how many pages of a guest's memory hold tests/guest/told's mark. */
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
    int fd = argc == 2 ? open(argv[1], O_RDONLY) : -1;
    if (fd < 0) return perror("pages"), 1;
    /* Not mapped: that would fill holes on tmpfs. */
    static char page[4096];
    long marked = 0;
    while (read(fd, page, sizeof page) == sizeof page) marked += !memcmp(page, "MARKED-PAGE", 11);
    printf("%ld\n", marked);
    return 0;
}
