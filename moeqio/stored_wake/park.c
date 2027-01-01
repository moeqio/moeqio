#include <stdint.h>

extern long ms_park(void);
extern void ms_notify(void);

/* Stack-owned nodes on one executor. The tail links to the oldest waiter. */
enum grant { NONE, ONE, BROADCAST };
struct waiter { struct waiter *next; enum grant granted; };

long stored_wake_signal(intptr_t *slot, long all) {
    struct waiter *tail = (struct waiter *)*slot;
    if (!tail) return 0;
    do {
        struct waiter *first = tail->next;
        if (first == tail) *slot = 0;
        else tail->next = first->next;
        first->granted = all ? BROADCAST : ONE;
    } while (all && *slot);
    ms_notify();
    return 1;
}

/* -1: cancelled after individual selection; caller must reissue once. */
static long arm(intptr_t *slot, const long *cancelled) {
    struct waiter *tail = (struct waiter *)*slot;
    struct waiter w = {tail ? tail->next : &w, 0};
    if (tail) tail->next = &w;
    *slot = (intptr_t)&w;
    while (!w.granted) {
        if (ms_park() && !(cancelled && *cancelled)) continue; /* unrelated wake: recheck grant */
        if (!w.granted) {
            tail = (struct waiter *)*slot;
            struct waiter *prev = tail;
            while (prev->next != &w) prev = prev->next;
            prev->next = w.next;
            if (tail == &w) *slot = prev == &w ? 0 : (intptr_t)prev;
        }
        return w.granted == ONE ? -1 : 0;
    }
    return 1;
}

long stored_wake_arm(intptr_t *slot) { return arm(slot, 0) == 1; }
long stored_wake_arm_cancellable(intptr_t *slot, const long *cancelled) {
    return arm(slot, cancelled);
}
