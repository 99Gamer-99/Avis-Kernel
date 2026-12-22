#define _GNU_SOURCE
#include <pthread.h>
#include <errno.h>
#include <unistd.h>

static _Thread_local volatile int thread_value = 34;
static pid_t pid, tid;
static int shared;

static void *worker(void *arg) {
    if (getpid() != pid || gettid() == tid || thread_value != 34) return 0;
    thread_value = 67;
    shared = *(int *)arg + thread_value;
    return arg;
}

int main(void) {
    pthread_attr_t a;
    pid = getpid();
    tid = gettid();
    thread_value = 42;
    if (pthread_attr_init(&a)) return 1;
    if (pthread_attr_setstacksize(&a, 1) != EINVAL) return 2;
    if (pthread_attr_setstacksize(&a, 65536)) return 3;
    for (int i=0; i<32; ++i) {
        void *out = 0;
        pthread_t t;
        if (pthread_create(&t, &a, worker, &i)) return 4;
        if (pthread_join(t, &out)) return 5;
        if (out != &i || thread_value != 42 || shared != i+67) return 6;
    }
    if (pthread_attr_destroy(&a)) return 7;
    return write(1,"JOIN",4) != 4;
}
