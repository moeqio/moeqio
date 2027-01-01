#include "subscription.h"
#include <pthread.h>
#include <stdlib.h>

struct ct_registration { size_t refs; int pending; };
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static ct_registration *active;
extern void ct_destroy(ct_registration *);

uintptr_t ct_open(void) {
    pthread_mutex_lock(&lock);
    ct_registration *r = NULL;
    if (!active && (r = calloc(1, sizeof *r))) {
        r->refs = 1;
        active = r;
    }
    pthread_mutex_unlock(&lock);
    return (uintptr_t)r;
}

ct_registration *ct_capture(void) {
    pthread_mutex_lock(&lock);
    ct_registration *r = active;
    if (r && r->refs == SIZE_MAX) r = NULL;
    if (r) ++r->refs;
    pthread_mutex_unlock(&lock);
    return r;
}

int32_t ct_post(ct_registration *token) {
    pthread_mutex_lock(&lock);
    int accepted = token && token == active;
    if (accepted) token->pending = 1;
    pthread_mutex_unlock(&lock);
    return accepted;
}

int32_t ct_take(uintptr_t handle) {
    ct_registration *owner = (ct_registration *)handle;
    pthread_mutex_lock(&lock);
    int ready = owner && owner == active && owner->pending;
    if (ready) owner->pending = 0;
    pthread_mutex_unlock(&lock);
    return ready;
}

void ct_release(ct_registration *token) {
    pthread_mutex_lock(&lock);
    int last = --token->refs == 0;
    pthread_mutex_unlock(&lock);
    if (last) ct_destroy(token);
}

void ct_retire(uintptr_t handle) {
    ct_registration *owner = (ct_registration *)handle;
    pthread_mutex_lock(&lock);
    if (active != owner) abort();
    active = NULL;
    pthread_mutex_unlock(&lock);
    ct_release(owner);
}
