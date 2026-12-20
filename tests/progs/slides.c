#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <sys/auxv.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#define DENY(expr,err,id) do { if ((expr)!=-1 || errno!=(err)) return (id); } while(0)

static void *fixed(uintptr_t base) {
    return mmap((void *)base,4096,3,MAP_PRIVATE|MAP_ANONYMOUS|MAP_FIXED,-1,0);
}
static int check(char **argv,char **envp,int second) {
    uintptr_t top=getauxval(AT_RANDOM)+96;
    if (top>0x3ffff000 || top<0x3ff00000 || top%4096 ||
        (uintptr_t)&top>=top || (uintptr_t)&top<top-65536) return 11;
    if (getauxval(AT_EXECFN)!=top-(second?1024:80)) return 12;
    if (second && (strcmp(argv[0],"self") || strcmp(envp[0],"VALUE=1") || envp[1])) return 13;
    DENY(syscall(SYS_getrandom,top,1,0),EFAULT,14);
    DENY(syscall(SYS_getrandom,top-65537,1,0),EFAULT,15);
    unsigned char *buf=mmap(0,4096,3,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
    uintptr_t base=(uintptr_t)buf;
    if (base<0x20000000 || base>0x2fe00000 || base%0x200000) return 16;
    *buf=37;
    if (fixed(base-4096)!=MAP_FAILED || errno!=EPERM) return 17;
    if (fixed(base+0x1000000)!=MAP_FAILED || errno!=EPERM) return 18;
    if ((uintptr_t)fixed(base+0xfff000)!=base+0xfff000 || munmap((void *)(base+0xfff000),4096)) return 19;
    /* Only the two user slots, never random bytes or privileged addresses. */
    unsigned char slots[]={(top>>12)&255,(base>>21)&127};
    if (write(1,slots,sizeof slots)!=sizeof slots) return 20;
    if (!second) {
        int pid=syscall(SYS_fork);
        if (pid<0) return 21;
        if (!pid) {
            if (*buf!=37 || getauxval(AT_RANDOM)+96!=top) _exit(22);
            *buf=38;
            char *args[]={"self","child",0}, *vars[]={"VALUE=1",0};
            if (execve("bad",args,vars)!=-1 || errno!=ENOEXEC ||
                *buf!=38 || mprotect(buf,4096,1)) _exit(23);
            execve("self",args,vars);
            _exit(24);
        }
        int status;
        if (waitpid(pid,&status,0)!=pid || status) return 25;
    }
    return *buf!=37 || munmap(buf,4096) ? 26 : 0;
}

int main(int argc,char **argv,char **envp) {
    if (argc!=2) return 10;
    return check(argv,envp,!strcmp(argv[1],"child"));
}
