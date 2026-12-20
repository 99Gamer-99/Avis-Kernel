/* Ring 3 observer of the immutable family budget. */
#include <errno.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#define DENY(expr,code,step) do { if ((expr)!=-1 || errno!=(code)) return step; } while (0)
static long pages(void) { return syscall(0x4156,3L,0L,0L); }
static char *reserve(long n) {
    return mmap(0,n*4096,3,MAP_ANONYMOUS|MAP_PRIVATE,-1,0);
}
static int collect(pid_t id) {
    int st;
    if (id!=2 || waitpid(id,&st,0)!=id || !WIFEXITED(st)) return 99;
    return WEXITSTATUS(st);
}
static int descriptors(char mode) {
    long limits[2]={0},raise[]={32,32};
    if (syscall(SYS_prlimit64,0,7,0,limits) || limits[0]!=4 || limits[1]!=4) return 10;
    DENY(syscall(SYS_prlimit64,0,7,raise,0),EPERM,11);
    const char *path=mode=='i' ? "image" : "data";
    if (openat(AT_FDCWD,path,O_RDONLY)!=3) return 12;
    DENY(openat(AT_FDCWD,path,O_RDONLY),EMFILE,13);
    if (mode=='.' || mode=='i') {
        DENY(openat(AT_FDCWD,"new",O_CREAT|O_WRONLY,0600),EMFILE,14);
        if (mode=='.') DENY(openat(AT_FDCWD,path,O_TRUNC|O_WRONLY),EMFILE,15);
        if (close(3)) return 16;
        DENY(openat(AT_FDCWD,"new",O_RDONLY),ENOENT,17);
        return openat(AT_FDCWD,path,O_RDONLY)!=3 ? 18 : 0;
    }
    DENY(socket(AF_INET,SOCK_DGRAM,0),EMFILE,19);
    if (close(3) || socket(AF_INET,SOCK_DGRAM,0)!=3) return 20;
    DENY(openat(AT_FDCWD,path,O_RDONLY),EMFILE,21);
    DENY(socket(AF_INET,SOCK_STREAM,0),EMFILE,22);
    if (close(3) || openat(AT_FDCWD,path,O_RDONLY)!=3) return 23;
    for (int i=0;i<2;i++) {
        pid_t id=fork();
        if (id==0) {
            DENY(openat(AT_FDCWD,path,O_RDONLY),EMFILE,24);
            if (close(3) || openat(AT_FDCWD,path,O_RDONLY)!=3) return 25;
            char *args[]={"self","verify",0};
            execve("self",args,0);
            return 26;
        }
        int rc=collect(id);
        if (rc) return rc;
    }
    char c=0;
    return read(3,&c,1)==1 && c=='M' ? 0 : 27;
}
static int verify(void) {
    DENY(openat(AT_FDCWD,"data",O_RDONLY),EMFILE,28);
    pid_t id=fork();
    if (!id) _exit(0);
    if (id!=-1 || errno!=EAGAIN) return 29;
    return 0;
}

static int memory(void) {
    long n=pages();
    if (n<200 || n>=347) return 30;
    char *buf=reserve(348-n);
    if (buf==MAP_FAILED || pages()!=350) return 31;
    *buf=42;
    char *extra=reserve(1);
    if (extra==MAP_FAILED || pages()!=351) return 32;
    pid_t denied=fork();
    if (!denied) _exit(0);
    if (denied!=-1 || errno!=EAGAIN) return 33;
    if (munmap(extra,4096) || *buf!=42 || pages()!=350) return 34;
    pid_t id=fork();
    if (!id) {
        if (*buf!=42 || pages()!=350) return 35;
        *buf=7;
        if (reserve(1)!=MAP_FAILED || errno!=ENOMEM || pages()!=350) return 36;
        long b=syscall(SYS_brk,0);
        long top=(b+4095)&-4096L;
        if (syscall(SYS_brk,top+1)!=b || pages()!=350) return 37;
        char *args[]={"tiny",0};
        DENY(execve("tiny",args,0),ENOMEM,38);
        if (*buf!=7 || pages()!=350) return 39;
        if (munmap(buf,(348-n)*4096) || pages()!=n) return 40;
        if (syscall(SYS_brk,top+1)!=top+1 || syscall(SYS_brk,b)!=b) return 41;
        return 0;
    }
    int rc=collect(id);
    if (rc) return rc;
    if (*buf!=42 || pages()!=350) return 42;
    // Up to 512 leaves share the first pair of table and record pages.
    long add=350;
    if (348-n+add>512) add-=2;
    if (reserve(add)==MAP_FAILED || pages()!=700) return 43;
    if (reserve(1)!=MAP_FAILED || errno!=ENOMEM || *buf!=42) return 44;
    return 0;
}

static int replacement(int deny) {
    long n=pages();
    if (n<200 || n>340 || reserve(374-n)==MAP_FAILED || pages()!=376) return 50;
    char *args[]={"tiny",0};
    if (!deny) { execve("tiny",args,0); return 51; }
    DENY(execve("tiny",args,0),ENOMEM,52);
    return pages()==376 ? 0 : 53;
}
int main(int argc,char **argv) {
    if (argc!=2) return 1;
    switch (argv[1][0]) {
    case 'm': return memory();
    case 'v': return verify();
    case 'x': return replacement(1);
    case 'y': return replacement(0);
    case 'z':
        DENY(openat(AT_FDCWD,"data",O_RDONLY),EMFILE,54);
        DENY(socket(AF_INET,SOCK_DGRAM,0),EMFILE,55);
        return verify();
    case 'f': case 'i': case '.': return descriptors(argv[1][0]);
    }
    return 2;
}
