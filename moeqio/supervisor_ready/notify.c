#include <errno.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

int supervisor_notify_ready(void) {
    const char *path = getenv("NOTIFY_SOCKET");
    if (!path) return 0;
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
    size_t len = strlen(path);
    if (path[0] != '/') return EINVAL;
    if (len >= sizeof(addr.sun_path)) return ENAMETOOLONG;
    memcpy(addr.sun_path, path, len + 1);
    int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (fd < 0) return errno;
    static const char message[] = "READY=1";
    ssize_t n;
    do {
        n = sendto(fd, message, sizeof(message) - 1, 0,
                   (struct sockaddr *)&addr, offsetof(struct sockaddr_un, sun_path) + len + 1);
    } while (n < 0 && errno == EINTR);
    int error = n < 0 ? errno : (n != sizeof(message) - 1 ? EIO : 0);
    close(fd);
    return error;
}
