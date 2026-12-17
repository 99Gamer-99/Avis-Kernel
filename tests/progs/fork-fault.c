#include <unistd.h>
#include <sys/wait.h>
#include <signal.h>
int main(void) {
    pid_t a=fork();
    if (a<0) return 1;
    if (!a) { *(volatile char *)0=1; _exit(2); }
    pid_t b=fork();
    if (b<0) return 3;
    if (!b) _exit(42);
    int x,y;
    if (waitpid(a,&x,0)!=a || !WIFSIGNALED(x) || WTERMSIG(x)!=SIGSEGV) return 4;
    if (waitpid(b,&y,0)!=b || y!=(42<<8)) return 5;
    return write(1,"OK\n",3)!=3;
}

