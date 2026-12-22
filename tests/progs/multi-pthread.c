/* Keep four glibc stacks alive concurrently, including guard pages. */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <unistd.h>

static atomic_uint started, go;
static _Thread_local volatile int value = 5;

static void *run(void *ptr) {
    int initial = value;
    value = (int)(intptr_t)ptr;
    atomic_fetch_add(&started, 1);
    while (!go) sched_yield();
    return initial == 5 && value == (int)(intptr_t)ptr ? ptr : 0;
}

int main(void) {
    pthread_t t[4];
    pthread_attr_t a;
    if (pthread_attr_init(&a) || pthread_attr_setstacksize(&a, 65536)) return 1;
    for (int i=0; i<4; i++) {
        if (pthread_create(t+i, &a, run, (void *)(intptr_t)(i+10))) return 2+i;
    }
    while (started < 4) sched_yield();
    go = 1;
    for (int i=0; i<4; i++) {
        void *out = 0;
        if (pthread_join(t[i], &out) || out != (void *)(intptr_t)(i+10)) return 6+i;
    }
    if (value != 5 || pthread_attr_destroy(&a)) return 10;
    return write(1, "PASS", 4) != 4;
}
