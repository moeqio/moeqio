#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <sys/pidfd.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

// Only this owner may wait for the child. No SIGCHLD auto-reaping.
int msvc_sidecar_start(const char *path, int *fd) {
    pid_t pid;
    char *const argv[] = {(char *)path, NULL};
    int err = posix_spawn(&pid, path, NULL, NULL, argv, environ);
    if (err) return -err;
    *fd = pidfd_open(pid, 0);
    if (*fd < 0) {
        err = errno;
        kill(pid, SIGKILL);
        while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
        return -err;
    }
    return pid;
}

// Return raw terminal status, -EAGAIN if live, or another negative errno.
int msvc_sidecar_poll(int pid) {
    int status;
    int got = waitpid(pid, &status, WNOHANG);
    if (got < 0) return -errno;
    return got ? status : -EAGAIN;
}

static int64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000000 + ts.tv_nsec;
}

static int until(int pid, int fd, int64_t deadline) {
    struct pollfd p = {.fd = fd, .events = POLLIN};
    for (;;) {
        int rc = msvc_sidecar_poll(pid);
        if (rc != -EAGAIN && rc != -EINTR) return rc;
        int64_t left = deadline - now_ns();
        if (left <= 0) return -ETIMEDOUT;
        if (poll(&p, 1, (int)((left + 999999) / 1000000)) < 0 && errno != EINTR)
            return -errno;
    }
}

int msvc_sidecar_stop(int pid, int fd) {
    if (pidfd_send_signal(fd, SIGTERM, NULL, 0) && errno != ESRCH) return -errno;
    int64_t start = now_ns();
    int rc = until(pid, fd, start + 50000000);
    if (rc != -ETIMEDOUT) return rc;
    if (pidfd_send_signal(fd, SIGKILL, NULL, 0) && errno != ESRCH) return -errno;
    return until(pid, fd, start + 1000000000);
}

void msvc_sidecar_drop(int pid, int fd) {
    if (pidfd_send_signal(fd, SIGKILL, NULL, 0) == 0 || errno == ESRCH) {
        while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
    }
    close(fd);
}
