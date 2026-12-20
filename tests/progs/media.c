/* A static reader is the only executable supplied by the boot environment. */
#include <errno.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#define DENY(expr,err,id) do { if ((expr)!=-1 || errno!=(err)) return (id); } while(0)
#define QUERY(p,b) syscall(SYS_access,p,(long)(b))

static int reader(int disk) {
    struct stat st;
    char b='?';
    int dir=openat(AT_FDCWD,".",O_DIRECTORY);
    int f=openat(dir,"data",O_RDONLY);
    if (dir!=3 || f!=4 || fstat(f,&st) || st.st_size!=8 ||
        read(f,&b,1)!=1 || b!='M' || lseek(f,0,SEEK_SET)) return 10;
    if (QUERY(".",X_OK|R_OK) || QUERY("data",R_OK)) return 11;
    DENY(QUERY("data",X_OK),EACCES,12);
    DENY(QUERY("data",W_OK),EACCES,13);
    DENY(QUERY(".",W_OK),EACCES,14);
    DENY(syscall(SYS_chmod,"data",0600L),EROFS,15);
    DENY(syscall(SYS_fchmodat,dir,"data",0600L),EROFS,16);
    DENY(openat(dir,"data",O_WRONLY),EROFS,17);
    DENY(openat(dir,"data",O_RDWR),EROFS,18);
    DENY(openat(dir,"data",O_TRUNC|O_WRONLY),EROFS,19);
    DENY(openat(dir,"data",O_APPEND),EROFS,20);
    DENY(openat(dir,"new",O_RDONLY|O_CREAT,0600),EROFS,21);
    struct open_how h={.flags=O_RDWR,.resolve=RESOLVE_BENEATH};
    DENY(syscall(SYS_openat2,dir,"data",&h,sizeof h),EROFS,22);
    char *args[]={"data",0};
    DENY(execve("data",args,0),EACCES,23);
    if (disk) {
        DENY(write(f,"X",1),EROFS,24);
        DENY(ftruncate(f,0),EROFS,25);
        DENY(mkdirat(dir,"bad",0700),EROFS,26);
        DENY(unlinkat(dir,"data",0),EROFS,27);
        DENY(renameat(dir,"data",dir,"bad"),EROFS,28);
        DENY(symlinkat("data",dir,"link"),EROFS,29);
        DENY(readlinkat(dir,"data",&b,1),EINVAL,30);
        if (fsync(f) || fdatasync(f)) return 31;
    }
    int flags=MAP_PRIVATE|(disk ? MAP_ANONYMOUS : 0);
    int source=disk ? -1 : f;
    if (mmap(0,4096,PROT_READ|PROT_EXEC,flags,source,0)!=MAP_FAILED || errno!=EACCES) return 32;
    char *p=mmap(0,4096,PROT_READ|PROT_WRITE,flags,source,0);
    if (p==MAP_FAILED || *p!=(disk ? 0 : 'M')) return 33;
    *p='Z';
    if (mprotect(p,4096,PROT_READ)) return 34;
    DENY(mprotect(p,4096,PROT_READ|PROT_EXEC),EACCES,35);
    if (*p!='Z' || munmap(p,4096)) return 36;
    if (read(f,&b,1)!=1 || b!='M' || close(f) || close(dir)) return 37;
    return 0;
}

int main(int argc,char **argv) {
    if (argc==3) {
        DENY(openat(AT_FDCWD,"data",0),EIO,40);
        DENY(openat(AT_FDCWD,"new",O_CREAT|O_WRONLY,0600),EIO,41);
        return 0;
    }
    if (argc!=2) return 42;
    int disk=argv[1][0]=='.';
    int rc=reader(disk);
    if (rc) return rc;
    int child=syscall(SYS_fork);
    if (child==0) _exit(reader(disk));
    int status;
    return child<1 || waitpid(child,&status,0)!=child || status ? 43 : reader(disk);
}
