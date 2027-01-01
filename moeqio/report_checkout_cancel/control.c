/* One sequential report service. IDs are never reused within the process.
 * stdin is a borrowed connected SOCK_SEQPACKET control channel: receive the
 * checkout id (native uint64), send it back to cancel, receive '+' or '-'. */
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <sqlite3.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <unistd.h>

struct checkout {
    uint64_t id;
    sqlite3 *db;
    int stop[2];
    pthread_t thread;
};

static void *listen_cancel(void *arg) {
    struct checkout *c = arg;
    struct pollfd fds[] = {{c->stop[0], POLLIN, 0}, {0, POLLIN, 0}};
    for (;;) {
        int rc = poll(fds, 2, -1);
        if (rc < 0 && errno == EINTR) continue;
        if (rc < 0 || fds[0].revents || !(fds[1].revents & POLLIN)) break;
        uint64_t requested;
        ssize_t n = recv(0, &requested, sizeof requested, MSG_TRUNC | MSG_DONTWAIT);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        int match = n == sizeof requested && requested == c->id;
        if (match) sqlite3_interrupt(c->db);
        if (send(0, match ? "+" : "-", 1, MSG_NOSIGNAL | MSG_DONTWAIT) != 1) break;
    }
    return NULL;
}

void report_checkout_end(void *arg) {
    struct checkout *c = arg;
    close(c->stop[1]);
    if (pthread_join(c->thread, NULL)) abort(); /* don't return a live borrow */
    close(c->stop[0]);
    free(c);
}

void *report_checkout_begin(sqlite3 *db) {
    static uint64_t last; /* accessed only by the sequential checkout owner */
    if (!sqlite3_threadsafe() || last == UINT64_MAX) return NULL;
    struct checkout *c = calloc(1, sizeof *c);
    if (!c) return NULL;
    c->db = db;
    c->id = ++last;
    if (pipe(c->stop)) { free(c); return NULL; }
    if (pthread_create(&c->thread, NULL, listen_cancel, c)) {
        close(c->stop[0]); close(c->stop[1]); free(c); return NULL;
    }
    if (send(0, &c->id, sizeof c->id, MSG_NOSIGNAL) != sizeof c->id) {
        report_checkout_end(c);
        return NULL;
    }
    return c;
}
