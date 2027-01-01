#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <stddef.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

// Accept counted bytes; never truncate to fit or interpret an abstract name.
int moeqio_unix_listen(const char *path, size_t len) {
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
    if (len >= sizeof(addr.sun_path)) return -ENAMETOOLONG;
    if (!len || memchr(path, 0, len)) return -EINVAL;
    memcpy(addr.sun_path, path, len);
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -errno;
    if (bind(fd, (struct sockaddr *)&addr,
                offsetof(struct sockaddr_un, sun_path) + len + 1) < 0 ||
        listen(fd, SOMAXCONN) < 0) {
        int err = errno;
        close(fd);
        return -err;
    }
    return fd;
}

// Pin the filesystem inode, not the listening descriptor's socket inode.
int moeqio_unix_listen_owned(const char *path, size_t len, int *entry) {
    if (!len || path[0] != '/') return -EINVAL;
    int fd = moeqio_unix_listen(path, len);
    if (fd < 0) return fd;
    char name[sizeof(((struct sockaddr_un *)0)->sun_path)] = {0};
    memcpy(name, path, len);  // validated by moeqio_unix_listen
    *entry = open(name, O_PATH | O_NOFOLLOW | O_CLOEXEC);
    if (*entry < 0) {
        int err = errno;
        close(fd);
        return -err;
    }
    return fd;
}

void moeqio_unix_release_name(const char *path, size_t len, int entry) {
    char name[sizeof(((struct sockaddr_un *)0)->sun_path)] = {0};
    memcpy(name, path, len);  // same counted name as at construction
    struct stat original, current;
    if (fstat(entry, &original) == 0 && S_ISSOCK(original.st_mode) &&
        lstat(name, &current) == 0 && original.st_dev == current.st_dev &&
        original.st_ino == current.st_ino)
        unlink(name);
    close(entry);
}