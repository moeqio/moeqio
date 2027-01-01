/* Scoped Linux control thread. Only the worker prepares, steps or closes db. */
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <sqlite3.h>
#include <stdlib.h>
#include <unistd.h>

struct control {
    sqlite3 *db;
    int command, notice, stop[2];
    int notified; /* worker only */
};

static int progress(void *arg) {
    struct control *c = arg;
    if (!c->notified) {
        c->notified = 1;
        ssize_t n;
        do n = write(c->notice, "running\n", 8); while (n < 0 && errno == EINTR);
    }
    return 0; /* Never cancel from progress. */
}

static void *listen_command(void *arg) {
    struct control *c = arg;
    struct pollfd fds[] = {{c->stop[0], POLLIN, 0}, {c->command, POLLIN, 0}};
    int rc;
    do rc = poll(fds, 2, -1); while (rc < 0 && errno == EINTR);
    if (rc > 0 && !fds[0].revents && (fds[1].revents & POLLIN)) {
        char cmd;
        ssize_t n;
        do n = read(c->command, &cmd, 1); while (n < 0 && errno == EINTR);
        if (n == 1 && cmd == 'C') sqlite3_interrupt(c->db);
    }
    return NULL;
}

int interrupt_report_step(sqlite3_stmt *stmt, int command, int notice) {
    struct control c = {.db = sqlite3_db_handle(stmt), .command = command, .notice = notice};
    if (!sqlite3_threadsafe() || pipe(c.stop)) return SQLITE_ERROR;
    pthread_t thread;
    int rc = SQLITE_ERROR;
    if (!pthread_create(&thread, NULL, listen_command, &c)) {
        sqlite3_progress_handler(c.db, 1000, progress, &c);
        rc = sqlite3_step(stmt);
        sqlite3_progress_handler(c.db, 0, NULL, NULL);
        close(c.stop[1]); /* POLLHUP even if the caller keeps command open */
        if (pthread_join(thread, NULL)) abort(); /* never return a live borrow */
    } else {
        close(c.stop[1]);
    }
    close(c.stop[0]);
    return rc;
}
