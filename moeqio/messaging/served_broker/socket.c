#include <stddef.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

// Abstract local socket: kernel drops the name on process exit (including KILL).
int broker_socket(const char *name, int server) {
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    size_t n = strlen(name);
    if (!n || n >= sizeof a.sun_path) return -1;
    memcpy(a.sun_path + 1, name, n);
    socklen_t size = offsetof(struct sockaddr_un, sun_path) + 1 + n;
    int fd = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
    if (fd < 0) return -1;
    struct timeval limit = {.tv_sec = 2};
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit) ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof limit) ||
        (server ? bind(fd, (struct sockaddr *)&a, size) || listen(fd, 4)
                : connect(fd, (struct sockaddr *)&a, size))) {
        close(fd);
        return -1;
    }
    return fd;
}
