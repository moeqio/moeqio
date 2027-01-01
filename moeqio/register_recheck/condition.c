#include <stdint.h>
#include <stddef.h>

extern long ms_park(void), ms_cancelled(void);
extern void ms_notify(void);

/* Stack registrations, confined to one cooperative Linux executor. A linked
 * node is armed; unlinking by signal makes its wake durable until checked. */
struct node { struct node *next, *prev; };

static void unlink_node(intptr_t *slot, struct node *n) {
    if (!n->next) return; /* already signalled */
    n->prev->next = n->next;
    n->next->prev = n->prev;
    if (*slot == (intptr_t)n)
        *slot = n->prev == n ? 0 : (intptr_t)n->prev;
    n->next = NULL;
}

void rr_signal(intptr_t *slot) {
    struct node *tail = (struct node *)*slot;
    if (tail) {
        unlink_node(slot, tail->next);
        ms_notify();
    }
}

long rr_take(intptr_t *slot, long (*take)(long), long ctx) {
    while (!ms_cancelled()) {
        struct node *tail = (struct node *)*slot;
        struct node n = { tail ? tail->next : &n, tail ? tail : &n };
        n.prev->next = &n;
        n.next->prev = &n;
        *slot = (intptr_t)&n;
        if (take(ctx)) {
            unlink_node(slot, &n);
            return 1;
        }
        while (n.next) {
            if (!ms_park()) {
                unlink_node(slot, &n);
                return 0;
            }
        }
    }
    return 0;
}
