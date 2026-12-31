// Makes the block device /dev/dm-N, printed, of a loop device: each write takes
// MS milliseconds, and the last 64 sectors can't be written.
// Usage: slow_disk LOOP SECTORS MS
#include <fcntl.h>
#include <linux/dm-ioctl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/sysmacros.h>

static union { struct dm_ioctl d; char bytes[4096]; } u;

static void call(int fd, unsigned long what, int targets, int flags) {
  u.d.version[0] = 4; u.d.data_size = sizeof u; u.d.data_start = sizeof u.d;
  u.d.target_count = targets; u.d.flags = flags;
  strcpy(u.d.name, "bloodvm-slow");
  if (ioctl(fd, what, &u)) { perror("device mapper"); exit(1); }
}

static char *add(char *at, unsigned long start, unsigned long sectors, const char *type, const char *args) {
  struct dm_target_spec *t = (void *)at;
  char *text = (char *)(t + 1);
  t->sector_start = start; t->length = sectors;
  strcpy(t->target_type, type); strcpy(text, args);
  t->next = (sizeof *t + strlen(args) + 8) & ~7ul;
  return at + t->next;
}

int main(int argc, char **argv) {
  int fd = open("/dev/mapper/control", O_RDWR);
  unsigned long sectors = atol(argv[2]);
  char args[256];
  call(fd, DM_DEV_CREATE, 0, 0);
  printf("/dev/dm-%u\n", minor(u.d.dev));
  memset(&u, 0, sizeof u);
  snprintf(args, sizeof args, "%s 0 0 %s 0 %s", argv[1], argv[1], argv[3]);
  add(add((char *)(&u.d + 1), 0, sectors - 64, "delay", args), sectors - 64, 64, "error", "");
  call(fd, DM_TABLE_LOAD, 2, 0);
  memset(&u, 0, sizeof u);
  call(fd, DM_DEV_SUSPEND, 0, 0);
}
