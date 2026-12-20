/* Dynamic guest only. The marker in each synthetic ELF is data, never called. */
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdint.h>
#include <sys/auxv.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

#define P 4096
#define DENY(call,n) do { if ((call)!=-1 || errno!=EACCES) return (n); } while (0)

static int refused(char *slot, int fd, size_t size, off_t off) {
    return mmap(slot,size,5,MAP_PRIVATE|MAP_FIXED,fd,off)==MAP_FAILED &&
           errno==EACCES && slot[0]==42 && slot[P]==43;
}

int main(void) {
    volatile double x=81;
    uintptr_t lib=(uintptr_t)&sqrt;
    uintptr_t exe=getauxval(AT_PHDR)-64, ld=getauxval(AT_BASE);
    if (sqrt(x)!=9 || lib<0x20000000 || lib>=0x30e00000 ||
        exe<0x400000 || exe>=0x8400000 || ld<0x10000000 || ld>=0x18000000) return 10;
    int fd=open("good",O_RDONLY);
    if (fd<0) return 11;
    char *slot=mmap(0,2*P,3,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
    if (slot==MAP_FAILED) return 12;
    slot[0]=42;
    slot[P]=43;
    if (mmap(0,P,5,MAP_PRIVATE|MAP_ANONYMOUS,-1,0)!=MAP_FAILED || errno!=EACCES) return 13;
    DENY(mprotect(slot,P,5),14);
    if (!refused(slot,fd,P,0)) return 15;
    if (!refused(slot,fd,2*P,P)) return 16;
    if (mmap(0,P,4,MAP_PRIVATE,fd,P)!=MAP_FAILED || errno!=EACCES) return 17;
    for (int i=0;i<14;i++) {
        char path[]="badA";
        path[3]+=i;
        int bad=open(path,O_RDONLY);
        if (bad<0 || !refused(slot,bad,P,P) || close(bad)) return 30+i;
    }
    if (mmap(slot,P,5,MAP_PRIVATE|MAP_FIXED,fd,P)!=slot || *slot!='Z' || slot[P]!=43) return 18;
    if (mprotect(slot,P,5)) return 19;
    DENY(mprotect(slot,P,3),20);
    if (mprotect(slot,P,1)) return 21;
    DENY(mprotect(slot,P,5),22);
    if (mprotect(slot+P,P,1)) return 23;
    DENY(mprotect(slot+P,P,3),24);
    int pid=fork();
    if (pid<0) return 25;
    if (!pid) _exit(mprotect(slot,P,5)==-1 && errno==EACCES && *slot=='Z' ? 0 : 26);
    int status;
    if (waitpid(pid,&status,0)!=pid || status || munmap(slot,2*P) || close(fd)) return 27;
    /* Do not expose addresses in test logs. Only compare low slot numbers. */
    unsigned char samples[]={exe>>12,ld>>12,lib>>21};
    return write(1,samples,sizeof samples)==sizeof samples ? 0 : 28;
}
