/* Linux/glibc only. All calls belong to the owning thread, never a signal
 * handler. Entries must return normally; do not unwind across this ABI. */
#define _GNU_SOURCE
#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

enum { STACK_BYTES = 256 * 1024 };
enum state { RUNNING, PARKED, WAIT_FD, DONE };
/* A lexical binding stack per execution context. Children inherit only the
 * visible value, never a pointer into the spawning stack. */
struct binding {
    struct binding *previous;
    long length;
    char bytes[];
};
struct task {
    struct binding *request;
    ucontext_t context;
    void (*entry)(long);
    long arg, ordinal;
    void *mapping;
    enum state state;
    struct pollfd watch;
    int64_t deadline_ns; /* -1 for an unbounded wait */
    int io_result;
    struct task *next;
};

struct root {
    struct binding *request;
    ucontext_t scheduler;
    struct task *ready, *tail, *parked, *current;
    struct task *io;
    size_t guard;
    long limit, live, key, last_ordinal;
    long failure_ordinal, failure_length;
    char *failure_text;
    int joining, cancelled, failed;
};
static _Thread_local struct root *root;
/* Only the identity namespace is shared; no shared scheduler state. */
static atomic_long last_key;

static long allocate_key(void) {
    long n = atomic_load_explicit(&last_key, memory_order_relaxed);
    while (n < LONG_MAX) {
        if (atomic_compare_exchange_weak_explicit(&last_key, &n, n + 1,
                memory_order_relaxed, memory_order_relaxed)) return n + 1;
    }
    return 0;
}

long ms_scope_key(void) { return root ? root->key : 0; }

static struct binding *binding_new(struct binding *previous, const char *s, long n) {
    struct binding *b = malloc(sizeof *b + (size_t)n);
    if (b) {
        b->previous = previous;
        b->length = n;
        if (n) memcpy(b->bytes, s, (size_t)n);
    }
    return b;
}

static struct binding **request_slot(void) {
    return root->current ? &root->current->request : &root->request;
}

long ms_request_push(const char *s, long n) {
    if (!root || n < 0 || (!s && n)) return 0;
    struct binding **slot = request_slot();
    struct binding *b = binding_new(*slot, s, n);
    if (!b) return 0;
    *slot = b;
    return 1;
}

void ms_request_pop(void) {
    struct binding **slot = request_slot();
    struct binding *old = *slot;
    *slot = old->previous;
    free(old);
}

const char *ms_request_get(long *length) {
    struct binding *b = root ? *request_slot() : NULL;
    *length = b ? b->length : 0;
    return b ? b->bytes : NULL;
}

long ms_open(long limit) {
    long page = sysconf(_SC_PAGESIZE);
    if (root || limit <= 0 || page <= 0 || STACK_BYTES % page) return 0;
    root = calloc(1, sizeof *root);
    if (!root) return 0;
    root->key = allocate_key();
    if (!root->key) { free(root); root = NULL; return 0; }
    root->limit = limit;
    root->guard = (size_t)page;
    return 1;
}

long ms_try_set_limit(long key, long limit) {
    if (!root || root->key != key || root->current || root->joining ||
        root->cancelled || root->live || limit <= 0) return 0;
    root->limit = limit;
    return 1;
}

static void enqueue(struct task *t) {
    t->next = NULL;
    if (root->tail) root->tail->next = t;
    else root->ready = t;
    root->tail = t;
}

static void trampoline(void) {
    struct task *t = root->current;
    t->entry(t->arg);
    t->state = DONE; /* Returning via uc_link restores the scheduler. */
}

long ms_spawn_tracked(void (*entry)(long), long arg) {
    if (!root || !entry || root->current || root->joining || root->cancelled ||
        root->live == root->limit || root->last_ordinal == LONG_MAX) return 0;
    struct task *t = calloc(1, sizeof *t);
    if (!t) return 0;
    size_t bytes = STACK_BYTES + 2 * root->guard;
    t->mapping = mmap(NULL, bytes, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (t->mapping == MAP_FAILED) { free(t); return 0; }
    char *stack = (char *)t->mapping + root->guard;
    if (mprotect(stack, STACK_BYTES, PROT_READ | PROT_WRITE) ||
        getcontext(&t->context)) {
        munmap(t->mapping, bytes);
        free(t);
        return 0;
    }
    if (root->request) {
        t->request = binding_new(NULL, root->request->bytes, root->request->length);
        if (!t->request) {
            munmap(t->mapping, bytes);
            free(t);
            return 0;
        }
    }
    t->context.uc_stack = (stack_t){.ss_sp = stack, .ss_size = STACK_BYTES};
    t->context.uc_link = &root->scheduler;
    t->entry = entry;
    t->arg = arg;
    makecontext(&t->context, trampoline, 0);
    enqueue(t);
    ++root->live;
    t->ordinal = ++root->last_ordinal;
    return t->ordinal;
}

long ms_spawn(void (*entry)(long), long arg) {
    return ms_spawn_tracked(entry, arg) != 0;
}

long ms_cancelled(void) { return root && root->cancelled; }

long ms_park(void) {
    if (!root || !root->current || root->cancelled) return 0;
    struct task *t = root->current;
    t->state = PARKED;
    if (swapcontext(&t->context, &root->scheduler)) abort();
    return !root->cancelled;
}

static void wake_all(struct task **list) {
    while (*list) {
        struct task *t = *list;
        *list = t->next;
        enqueue(t);
    }
}

void ms_notify(void) {
    if (!root) return;
    wake_all(&root->parked);
    /* A negative pollfd is a timed channel wait, never an fd wait. */
    struct task **link = &root->io;
    while (*link) {
        struct task *t = *link;
        if (t->watch.fd >= 0) { link = &t->next; continue; }
        *link = t->next;
        t->io_result = 1;
        enqueue(t);
    }
}

static long wait_fd(long fd, long writing, int64_t deadline_ns) {
    if (!root || !root->current) return -1;
    if (root->cancelled) return 0;
    if (fd < 0 || fd > INT_MAX || (writing != 0 && writing != 1)) return -1;
    struct task *t = root->current;
    t->watch = (struct pollfd){.fd = (int)fd, .events = writing ? POLLOUT : POLLIN};
    t->deadline_ns = deadline_ns;
    t->state = WAIT_FD;
    if (swapcontext(&t->context, &root->scheduler)) abort();
    return root->cancelled ? 0 : t->io_result;
}

long ms_wait_fd(long fd, long writing) { return wait_fd(fd, writing, -1); }

/* Private backend ABI. Absolute CLOCK_MONOTONIC nanoseconds. */
long ms_wait_fd_until(long fd, long writing, int64_t deadline_ns) {
    if (deadline_ns < 0) return -1;
    return wait_fd(fd, writing, deadline_ns);
}

int64_t ms_monotonic_ns(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts)) return -1;
    if (ts.tv_sec > (INT64_MAX - ts.tv_nsec) / 1000000000) return INT64_MAX;
    return (int64_t)ts.tv_sec * 1000000000 + ts.tv_nsec;
}

/* Notification or absolute deadline, via the same poll loop as fd waits. */
long ms_park_until(int64_t deadline_ns) {
    if (!root || !root->current || deadline_ns < 0) return -1;
    if (root->cancelled) return 0;
    struct task *t = root->current;
    t->watch = (struct pollfd){.fd = -1};
    t->deadline_ns = deadline_ns;
    t->state = WAIT_FD;
    if (swapcontext(&t->context, &root->scheduler)) abort();
    return root->cancelled ? 0 : t->io_result;
}

/* One slot per parked task, bounded by the admitted child count. The list
 * cannot change while the owner thread is polling. */
static void poll_io(void) {
    size_t n = 0;
    int64_t earliest = -1, now = -1;
    for (struct task *t = root->io; t; t = t->next) {
        if (t->watch.fd >= 0) ++n;
        if (t->deadline_ns >= 0 && (earliest < 0 || t->deadline_ns < earliest))
            earliest = t->deadline_ns;
    }
    if (root->ready && earliest < 0) return; /* legacy idle-only poll */
    // Timer-only waits do not consume the process poll descriptor budget.
    struct pollfd *fds = n ? calloc(n, sizeof *fds) : NULL;
    int rc = -1;
    if (!n || fds) {
        size_t i = 0;
        for (struct task *t = root->io; t; t = t->next)
            if (t->watch.fd >= 0) fds[i++] = t->watch;
        int timeout = root->ready ? 0 : -1;
        if (earliest >= 0) {
            now = ms_monotonic_ns();
            if (!root->ready && now >= 0) {
                int64_t ns = earliest > now ? earliest - now : 0;
                int64_t ms = ns / 1000000 + (ns % 1000000 != 0);
                timeout = ms > INT_MAX ? INT_MAX : (int)ms;
            }
        }
        if (earliest < 0 || now >= 0) {
            rc = poll(fds, n, timeout);
            /* Ignore revents on EINTR. Expire due waits and recompute on
             * the next turn rather than restarting a relative timeout. */
            if (rc < 0 && errno == EINTR) rc = 0;
            if (earliest >= 0 && (now = ms_monotonic_ns()) < 0) rc = -1;
        }
    }
    struct task **link = &root->io;
    for (size_t i = 0; *link;) {
        struct task *t = *link;
        short events = 0;
        if (t->watch.fd >= 0) {
            if (rc > 0) events = fds[i].revents;
            ++i;
        }
        int expired = t->deadline_ns >= 0 && t->deadline_ns <= now;
        if (rc < 0 || events || expired) {
            /* HUP/ERR also permit a retry: the syscall reports EOF/error. */
            t->io_result = rc < 0 || (events & POLLNVAL) ? -1 : expired ? -2 : 1;
            *link = t->next;
            enqueue(t);
        } else link = &t->next;
    }
    free(fds);
}

void ms_cancel(void) {
    if (!root) return;
    root->cancelled = 1;
    ms_notify();
    wake_all(&root->io);
}

void ms_fail_with_text(const char *text, long length) {
    if (!root || !root->current) return;
    if (!root->failed) {
        root->failed = 1;
        root->failure_ordinal = root->current->ordinal;
        if (text && length >= 0) {
            root->failure_text = malloc(length ? (size_t)length : 1);
            if (root->failure_text) {
                memcpy(root->failure_text, text, (size_t)length);
                root->failure_length = length;
            }
        }
    }
    ms_cancel();
}

void ms_fail(void) { ms_fail_with_text(NULL, 0); }

/* Borrowed until ms_close; NULL means a generic failure (also on OOM). */
const char *ms_failure_text(long *ordinal, long *length) {
    *ordinal = root ? root->failure_ordinal : 0;
    *length = root ? root->failure_length : 0;
    return root ? root->failure_text : NULL;
}

/* Run one scheduler turn. Only a fully reaped child returns an ordinal. */
static long step(void) {
    if (root->io) poll_io();
    struct task *t = root->ready;
    if (!t) {
        if (!root->io) pause(); /* Channel-only quiescence is still a deadlock. */
        return 0;
    }
    root->ready = t->next;
    if (!root->ready) root->tail = NULL;
    t->state = RUNNING;
    root->current = t;
    if (swapcontext(&root->scheduler, &t->context)) abort();
    root->current = NULL;
    if (t->state == PARKED || t->state == WAIT_FD) {
        struct task **list = t->state == PARKED ? &root->parked : &root->io;
        t->next = *list;
        *list = t;
        return 0;
    }
    if (t->state != DONE) abort();
    long ordinal = t->ordinal;
    munmap(t->mapping, STACK_BYTES + 2 * root->guard);
    free(t->request);
    free(t);
    --root->live;
    return ordinal;
}

static int contains(struct task *list, long ordinal) {
    for (; list; list = list->next) if (list->ordinal == ordinal) return 1;
    return 0;
}

long ms_wait_child(long key, long ordinal) {
    if (!root || key != root->key || root->current || ordinal <= 0 ||
        ordinal > root->last_ordinal) return -1;
    if (root->cancelled) return 0;
    /* Successful admissions form a dense range. On the root stack every
     * live child is queued, so absence proves reap without tombstones. */
    if (contains(root->ready, ordinal) || contains(root->parked, ordinal) ||
        contains(root->io, ordinal)) {
        while (!root->cancelled && step() != ordinal) {}
    }
    return !root->cancelled;
}

long ms_join(void) {
    if (!root || root->current) return 0;
    root->joining = 1;
    while (root->live) step();
    return !root->failed;
}

void ms_close(void) {
    if (!root || root->live) return;
    free(root->failure_text);
    free(root);
    root = NULL;
}