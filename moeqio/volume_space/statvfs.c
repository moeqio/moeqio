#include <errno.h>
#include <stdint.h>
#include <sys/statvfs.h>

/* Keep the platform's struct statvfs layout out of the Mojo ABI. */
int moeqio_volume_counts(const char *path, uint64_t *blocks, uint64_t *free_blocks,
                          uint64_t *available, uint64_t *fragment_size) {
    struct statvfs s;
    if (statvfs(path, &s) != 0) return errno;
    *blocks = s.f_blocks;
    *free_blocks = s.f_bfree;
    *available = s.f_bavail;
    *fragment_size = s.f_frsize;
    return 0;
}
