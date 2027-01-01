/* Linux direct-child adapter. FILTER_PATH is fixed by the native build. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * INT64_C(1000) + ts.tv_nsec / 1000000;
}

static void drop(int *fd) {
    if (*fd >= 0) close(*fd);
    *fd = -1;
}

/* Suppress only a new SIGPIPE from this write, never change disposition. */
static ssize_t send_input(int fd, const void *p, size_t n) {
    sigset_t set, old, pending;
    sigemptyset(&set);
    sigaddset(&set, SIGPIPE);
    int rc = pthread_sigmask(SIG_BLOCK, &set, &old);
    if (rc) { errno = rc; return -1; }
    sigpending(&pending);
    ssize_t w = write(fd, p, n);
    int saved = errno;
    if (w < 0 && saved == EPIPE && !sigismember(&pending, SIGPIPE)) {
        struct timespec zero = {0};
        while (sigtimedwait(&set, NULL, &zero) < 0 && errno == EINTR) {}
    }
    pthread_sigmask(SIG_SETMASK, &old, NULL);
    errno = saved;
    return w;
}

/* Return exit code or negative errno. Only parent endpoints are nonblocking. */
int msvc_pipe_exchange_with_policy(const unsigned char *input, int n, int budget, int cap,
                       unsigned char *out, unsigned char *err, int *no, int *ne,
                       int allow_early_stdin_close) {
    int64_t end = now_ms() + budget;
    int p[3][2] = {{-1,-1},{-1,-1},{-1,-1}};
    int *parent[] = {&p[0][1], &p[1][0], &p[2][0]};
    int *sizes[] = {NULL, no, ne};
    unsigned char *buffers[] = {NULL, out, err};
    int sent = 0, result = -EIO, status;
    pid_t pid = -1;
    posix_spawn_file_actions_t actions;
    int rc = posix_spawn_file_actions_init(&actions);
    if (rc) return -rc;
    *no = *ne = 0;
    for (int i = 0; i < 3; i++) {
        if (pipe2(p[i], O_CLOEXEC) < 0) goto sysfail;
        // Keep all sources above stdio, even with a closed inherited stream.
        for (int j = 0; j < 2; j++) {
            if (p[i][j] > 2) continue;
            int high = fcntl(p[i][j], F_DUPFD_CLOEXEC, 3);
            if (high < 0) goto sysfail;
            close(p[i][j]);
            p[i][j] = high;
        }
        if (fcntl(*parent[i], F_SETPIPE_SZ, 4096) < 0 ||
            fcntl(*parent[i], F_SETFL, O_NONBLOCK) < 0) goto sysfail;
        rc = posix_spawn_file_actions_adddup2(&actions, p[i][i != 0], i);
        if (rc) { result = -rc; goto done; }
    }
    char *argv[] = {FILTER_PATH, NULL}, *env[] = {NULL};
    pid_t child;
    rc = posix_spawn(&child, FILTER_PATH, &actions, NULL, argv, env);
    if (rc) { result = -rc; goto done; }
    pid = child;
    for (int i = 0; i < 3; i++) drop(&p[i][i != 0]);
    while (1) {
        int64_t left = end - now_ms();
        if (left <= 0) { result = -ETIMEDOUT; break; }
        if (sent == n) drop(parent[0]);
        struct pollfd fds[3];
        for (int i = 0; i < 3; i++)
            fds[i] = (struct pollfd){*parent[i], i ? POLLIN : POLLOUT, 0};
        if (*parent[0] < 0 && *parent[1] < 0 && *parent[2] < 0) {
            rc = waitpid(pid, &status, WNOHANG);
            if (rc == pid) {
                pid = -1;
                result = WIFEXITED(status) ? WEXITSTATUS(status) : -ECANCELED;
                break;
            }
            if (rc < 0 && errno != EINTR) {
                if (errno == ECHILD) pid = -1;
                goto sysfail;
            }
            if (left > 2) left = 2;
        }
        rc = poll(fds, 3, (int)left);
        if (rc < 0 && errno != EINTR) goto sysfail;
        if (rc <= 0) continue;
        for (int i = 0; i < 3; i++) {
            if (!fds[i].revents) continue;
            ssize_t count;
            if (i == 0) {
                count = send_input(*parent[i], input + sent, n - sent);
                if (count < 0 && errno == EPIPE && allow_early_stdin_close) {
                    drop(parent[0]);
                    continue;  // Still drain both outputs and wait under the same deadline.
                }
                if (count > 0) sent += (int)count;
            } else {
                unsigned char chunk[4096];
                count = read(*parent[i], chunk, sizeof(chunk));
                if (!count) drop(parent[i]);
                if (count > cap - *no - *ne) { result = -EOVERFLOW; goto done; }
                if (count > 0) {
                    memcpy(buffers[i] + *sizes[i], chunk, count);
                    *sizes[i] += (int)count;
                }
            }
            if (count < 0 && errno != EAGAIN && errno != EINTR) goto sysfail;
        }
    }
    goto done;
sysfail:
    result = -errno;
done:
    posix_spawn_file_actions_destroy(&actions);
    for (int i = 0; i < 3; i++) for (int j = 0; j < 2; j++) drop(&p[i][j]);
    if (pid > 0) {
        kill(pid, SIGKILL);
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    }
    return result;
}
