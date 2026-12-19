/* Only run as a guest. 0x4156 is an Avis extension. */
#include <errno.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

static long q(long op) { return syscall(0x4156, op, 0L, 0L); }
static long limit(long pages, long ticks) { return syscall(0x4156, 0L, pages, ticks); }
static void *map(void *at, long n, int flags) {
    return mmap(at, n*4096, 3, MAP_PRIVATE|MAP_ANONYMOUS|flags, -1, 0);
}
static int memory(void) {
    long n=q(3);
    if (q(1)!=600 || q(2)!=80 || n<30 || n>500) return 10;
    if (limit(601,30)!=-1 || errno!=EPERM || q(2)!=80) return 11;
    if (limit(n,81)!=-1 || errno!=EPERM || q(1)!=600) return 12;
    if (limit(n-1,40)!=-1 || errno!=EINVAL || q(2)!=80) return 13;
    if (limit(-1,0)!=-1 || errno!=EPERM || limit(0,-1)!=-1 || errno!=EPERM ||
        q(5)!=-1 || errno!=EINVAL || syscall(0x4156,1L,1L,0L)!=-1 || errno!=EINVAL) return 14;
    if (limit(n+3,0) || q(1)!=n+3) return 15;
    if (map((void *)0x20e00000,1,MAP_FIXED)!=MAP_FAILED || errno!=ENOMEM) return 16;
    if (q(3)!=n) return 17;
    char *p=map(0,1,0);
    if (p==MAP_FAILED || q(3)!=n+3) return 18;
    *p=42;
    if (map(p,2,MAP_FIXED)!=MAP_FAILED || errno!=ENOMEM || *p!=42) return 19;
    if (mprotect(p,4096,PROT_NONE) || map(0,1,0)!=MAP_FAILED || errno!=ENOMEM) return 20;
    if (map(p,1,MAP_FIXED)!=p || *p || q(3)!=n+3) return 21;
    long b=syscall(SYS_brk,0);
    long top=(b+4095)&-4096L;
    if (syscall(SYS_brk,top+1)!=b || q(3)!=n+3) return 22;
    if (munmap(p,4096) || q(3)!=n) return 23;
    if (syscall(SYS_brk,top+8193)!=top+8193 || q(3)!=n+3 ||
        syscall(SYS_brk,b)!=b || q(3)!=n) return 24;
    char *args[]={"big",0}, *env[]={0};
    if (execve("big",args,env)!=-1 || errno!=ENOMEM || q(1)!=n+3 || q(3)!=n) return 25;
    return 0;
}
static int family(void) {
    long n=q(3);
    if (limit(540,70)) return 30;
    while (q(4)<2) {}
    pid_t bad=fork();
    if (bad<0) return 31;
    if (!bad) {
        if (q(1)!=540 || q(2)!=70 || q(4)>=2) _exit(32);
        if (limit(0,8) || map(0,20,0)==MAP_FAILED || open("self",O_RDONLY)<0) _exit(33);
        while (q(4)<2) {}
        if (limit(n+30,1)!=-1 || errno!=EINVAL || q(1)!=540) _exit(34);
        for (;;) {}
    }
    pid_t peer=fork();
    if (peer<0) return 35;
    if (!peer) {
        if (limit(n,50) || map(0,1,0)!=MAP_FAILED || errno!=ENOMEM) _exit(36);
        _exit(42);
    }
    int status;
    if (waitpid(bad,&status,0)!=bad) return 37;
    if (status!=24) return WIFEXITED(status) ? 50+WEXITSTATUS(status) : 38;
    if (waitpid(peer,&status,0)!=peer || status!=42*256) return 39;
    if (q(1)!=540 || q(2)!=70 || q(3)!=n || q(4)<2) return 40;
    pid_t again=fork();
    if (!again) {
        if (limit(500,60)) _exit(41);
        while (q(4)<2) {}
        char *args[]={"self","verify",0}, *env[]={0};
        execve("self",args,env);
        _exit(42);
    }
    if (again!=bad || waitpid(again,&status,0)!=again || status) return 43;
    return 0;
}
int main(int argc, char **argv) {
    if (argc!=2) return 1;
    switch (argv[1][0]) {
    case 'm': return memory();
    case 'f': return family();
    case 'v': return q(1)!=500 || q(2)!=60 || q(4)<2;
    case 'r':
        if (fork()==0) {
            while (getppid()!=0) {}
            if (q(1)==600 && q(2)==80 && map(0,4,0)!=MAP_FAILED) write(1,"peer",4);
            _exit(0);
        }
        if (limit(0,q(4)+3)) return 2;
        for (;;) {}
    }
    return 3;
}
