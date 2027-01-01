#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static int distinct_from(int stream, const struct stat *sink) {
    struct stat other;
    return fstat(stream, &other) == 0 &&
           (other.st_dev != sink->st_dev || other.st_ino != sink->st_ino);
}

int moeqio_audit_file_append(const char *path, const unsigned char *data, size_t len) {
    int fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_NONBLOCK | O_CLOEXEC | O_NOCTTY, 0666);
    if (fd < 0) return -1;

    struct stat sink;
    int ok = fstat(fd, &sink) == 0 && S_ISREG(sink.st_mode) &&
             distinct_from(STDOUT_FILENO, &sink) && distinct_from(STDERR_FILENO, &sink);
    while (ok && len != 0) {
        ssize_t n = write(fd, data, len);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { ok = 0; break; }
        data += n;
        len -= (size_t)n;
    }
    return close(fd) == 0 && ok ? 0 : -1;
}
