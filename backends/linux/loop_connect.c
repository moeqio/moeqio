#define _POSIX_C_SOURCE 200809L
#include <arpa/inet.h>
#include <errno.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>

long ms_wait_fd_until(long, long, int64_t);
long ms_cancelled(void);

static int check_budget(int64_t deadline) {
    struct timespec ts;
    if (ms_cancelled()) return ECANCELED;
    if (clock_gettime(CLOCK_MONOTONIC, &ts)) return errno;
    return ts.tv_sec * INT64_C(1000000000) + ts.tv_nsec >= deadline ? ETIMEDOUT : 0;
}

/* Linux LP64: owned descriptor or negative errno. No address argument. */
long loop_connect_until(long port, int64_t deadline) {
    if (port < 1 || port > 65535 || deadline < 0) return -EINVAL;
    int error = check_budget(deadline);
    if (error) return -error;
    int fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if (fd < 0) return -errno;
    struct sockaddr_in addr = { .sin_family = AF_INET, .sin_port = htons(port),
                                .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        error = errno;
        if (error != EINPROGRESS) goto failed;
        long ready = ms_wait_fd_until(fd, 1, deadline);
        if (ready != 1) {
            error = ready == -2 ? ETIMEDOUT : ready == 0 ? ECANCELED : EIO;
            goto failed;
        }
        /* POLLOUT/POLLERR/POLLHUP do not by themselves mean success. */
        socklen_t size = sizeof(error);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) < 0) error = errno;
        if (error) goto failed;
    }
    error = check_budget(deadline);
    if (!error) return fd;
failed:
    close(fd);
    return -error;
}
