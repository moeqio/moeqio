/* Linux process-entry adapter. Call before threads or exec, not in a handler. */
#include <signal.h>
#include <sys/signalfd.h>
#include <unistd.h>

int drain_signal_stdin(void) {
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGTERM);
    if (sigprocmask(SIG_BLOCK, &mask, NULL) == -1) return -1;
    int fd = signalfd(-1, &mask, SFD_NONBLOCK);
    if (fd < 0) return -1;
    if (fd == STDIN_FILENO) return 0;
    int result = dup2(fd, STDIN_FILENO);
    close(fd);
    return result;
}
