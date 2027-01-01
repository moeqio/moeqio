#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <sys/stat.h>
#include <unistd.h>

int resume_stat(int fd, uint64_t *identity, int64_t *size) {
    struct stat st;
    if (fstat(fd, &st) < 0 || st.st_size < 0) return -1;
    identity[0] = st.st_dev;
    identity[1] = st.st_ino;
    *size = st.st_size;
    return 0;
}

int resume_seek(int fd, int64_t offset) {
    // A persisted nonzero position must immediately follow LF.
    unsigned char prev;
    if (offset && (pread(fd, &prev, 1, offset - 1) != 1 || prev != 10)) return -1;
    return lseek(fd, offset, SEEK_SET) == offset ? 0 : -1;
}
