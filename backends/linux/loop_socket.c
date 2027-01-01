#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <limits.h>
#include <sys/socket.h>
#include <unistd.h>

/* Do not let a wide ABI argument alias another descriptor on narrowing. */
static int valid_fd(long fd) { return fd >= 0 && fd <= INT_MAX; }

long net_listen(void) {
    int fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if (fd < 0) return -1;
    struct sockaddr_in addr = {
        .sin_family = AF_INET, .sin_port = 0,
        .sin_addr = { .s_addr = htonl(INADDR_LOOPBACK) }
    };
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 ||
        listen(fd, SOMAXCONN) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

long net_port(long fd) {
    struct sockaddr_in addr;
    socklen_t n = sizeof(addr);
    if (!valid_fd(fd) || getsockname((int)fd, (struct sockaddr *)&addr, &n) < 0 ||
        n != sizeof(addr) || addr.sin_family != AF_INET) return -1;
    return ntohs(addr.sin_port);
}

static long io_result(long rc) {
    if (rc >= 0) return rc;
    return errno == EAGAIN || errno == EWOULDBLOCK ? -2 : -1;
}

/* Serving only: distinguish resource pressure from would-block (-2)
 * and permanent failure (-1) while errno still belongs to accept4. */
long net_accept_classified(long fd) {
    if (!valid_fd(fd)) return -1;
    int rc;
    do { rc = accept4((int)fd, NULL, NULL, SOCK_NONBLOCK | SOCK_CLOEXEC); }
    while (rc < 0 && errno == EINTR);
    if (rc < 0 && (errno == EMFILE || errno == ENFILE ||
                   errno == ENOBUFS || errno == ENOMEM)) return -3;
    return io_result(rc);
}

long net_accept(long fd) {
    long rc = net_accept_classified(fd);
    return rc == -3 ? -1 : rc;
}

long net_read(long fd, void *buf, long n) {
    if (!valid_fd(fd) || n < 0) return -1;
    ssize_t rc;
    do { rc = recv((int)fd, buf, (size_t)n, MSG_DONTWAIT); }
    while (rc < 0 && errno == EINTR);
    return io_result(rc);
}

long net_write(long fd, const void *buf, long n) {
    if (!valid_fd(fd) || n < 0) return -1;
    ssize_t rc;
    do { rc = send((int)fd, buf, (size_t)n, MSG_DONTWAIT | MSG_NOSIGNAL); }
    while (rc < 0 && errno == EINTR);
    return io_result(rc);
}

void net_close(long fd) {
    if (valid_fd(fd)) close((int)fd); /* Linux releases the fd even on EINTR. */
}
