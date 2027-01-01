#define _GNU_SOURCE
#include <stdint.h>
#include <errno.h>
#include <stddef.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

// Accept counted bytes; never truncate to fit or interpret an abstract name.
int moeqio_local_stream_connect(const char *path, size_t len) {
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
    if (len >= sizeof(addr.sun_path)) return -ENAMETOOLONG;
    if (!len || memchr(path, 0, len)) return -EINVAL;
    memcpy(addr.sun_path, path, len);
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -errno;
    if (connect(fd, (struct sockaddr *)&addr,
                offsetof(struct sockaddr_un, sun_path) + len + 1) < 0) {
        int err = errno;
        close(fd);
        return -err;
    }
    return fd;
}

int moeqio_local_stream_peer_credentials(int fd, int32_t *pid, uint32_t *uid,
                                          uint32_t *gid) {
    struct ucred peer;
    socklen_t len = sizeof(peer);
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &len) < 0) return -errno;
    if (len != sizeof(peer)) return -EIO;
    *pid = peer.pid;
    *uid = peer.uid;
    *gid = peer.gid;
    return 0;
}
