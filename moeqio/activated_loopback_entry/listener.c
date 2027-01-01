#include <arpa/inet.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int option_is(int fd, int option, int expected) {
    int value;
    socklen_t size = sizeof(value);
    return getsockopt(fd, SOL_SOCKET, option, &value, &size) == 0 &&
           size == sizeof(value) && value == expected;
}

int activated_loopback_listener(void) {
    const int fd = 3;
    char expected[32];
    snprintf(expected, sizeof(expected), "%ld", (long)getpid());
    const char *pid = getenv("LISTEN_PID"), *count = getenv("LISTEN_FDS");
    if (!pid || strcmp(pid, expected) || !count || strcmp(count, "1")) return -1;

    struct sockaddr_in addr;
    socklen_t len = sizeof(addr);
    if (!option_is(fd, SO_TYPE, SOCK_STREAM) || !option_is(fd, SO_ACCEPTCONN, 1) ||
        getsockname(fd, (struct sockaddr *)&addr, &len) || len != sizeof(addr) ||
        addr.sin_family != AF_INET || (ntohl(addr.sin_addr.s_addr) >> 24) != 127) return -1;

    int flags = fcntl(fd, F_GETFL), fdflags = fcntl(fd, F_GETFD);
    if (flags < 0 || fdflags < 0 || fcntl(fd, F_SETFD, fdflags | FD_CLOEXEC) ||
        fcntl(fd, F_SETFL, flags | O_NONBLOCK)) return -1;
    return fd;
}
