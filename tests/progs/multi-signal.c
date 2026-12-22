/* Five independent signal stacks and rseq registrations, one address space. */
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <sys/rseq.h>
#include <unistd.h>

static _Thread_local volatile sig_atomic_t caught;
static atomic_int ready, go;

static void handle(int num, siginfo_t *si, void *ctx) {
    if (num == SIGUSR1 && si && si->si_signo == num && si->si_pid == getpid() && ctx)
        caught++;
}

static int exercise(void) {
    cpu_set_t set;
    if (sched_getaffinity(0, sizeof(set), &set) || CPU_COUNT(&set) == 0) return 2;
    int cpu = sched_getcpu();
    if (cpu < 0 || cpu >= CPU_SETSIZE || !CPU_ISSET(cpu, &set)) return 3;
    /* The thread may migrate between calls. Both samples must be in the mask. */
    volatile struct rseq *area = (void *)((char *)__builtin_thread_pointer() + __rseq_offset);
    if (!__rseq_size) return 4;
    uint32_t id = area->cpu_id;
    if (id >= CPU_SETSIZE || !CPU_ISSET(id, &set)) return 4;
    for (int i = 1; i <= 10; i++)
        if (raise(SIGUSR1) || caught != i) return 5;
    return 0;
}

static void *child(void *unused) {
    (void)unused;
    ready++;
    while (!go) sched_yield();
    return (void *)(intptr_t)exercise();
}

int main(void) {
    struct sigaction act = {0};
    act.sa_flags = SA_SIGINFO;
    act.sa_sigaction = handle;
    if (sigemptyset(&act.sa_mask) || sigaction(SIGUSR1, &act, 0)) return 1;
    pthread_t t[4];
    pthread_attr_t a;
    if (pthread_attr_init(&a) || pthread_attr_setstacksize(&a, 65536)) return 6;
    for (int j = 0; j < 4; j++)
        if (pthread_create(t+j, &a, child, 0)) return 7;
    if (pthread_attr_destroy(&a)) return 9;
    while (ready != 4) sched_yield();
    go = 1;
    int result = exercise();
    if (result) return result;
    for (int j = 0; j < 4; j++) {
        void *v;
        if (pthread_join(t[j], &v)) return 8;
        if (v) return (int)(intptr_t)v + 10;
    }
    return write(1, "OK", 2) != 2;
}
