#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <stdint.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

int64_t lease_now_ms(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) return -1;
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

// One bounded packet per connection. Never interpret a truncated prefix.
int lease_accept(int listener) {
    int fd;
    do { fd = accept(listener, NULL, NULL); }
    while (fd < 0 && (errno == EINTR || errno == EAGAIN));
    return fd;
}
