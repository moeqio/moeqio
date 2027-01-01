#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <spawn.h>
#include <sys/pidfd.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

int msvc_isolated_sidecar_start(const char *path, int *fd) {
    posix_spawn_file_actions_t actions;
    int err = posix_spawn_file_actions_init(&actions);
    if (err) return -err;
    pid_t pid;
    char *const argv[] = {(char *)path, NULL};
    err = posix_spawn_file_actions_addclosefrom_np(&actions, 3);
    if (!err) err = posix_spawn(&pid, path, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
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
