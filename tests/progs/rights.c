/* Avis fd_limit is local to a file descriptor in the calling process. */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

enum { RD=1, WR=2, RESIZE=4, STAT=8, SEEK=16, SYNC=32, LOOKUP=64, MAP=128 };
#define BAD(expr,err,id) do { if ((expr)!=-1 || errno!=(err)) return (id); } while(0)
static long keep(long fd, unsigned long rights) { return syscall(0x4157,fd,rights); }

static int disk(void) {
    char b='?';
    struct stat st;
    int dir=openat(AT_FDCWD,".",O_DIRECTORY);
    int f=openat(dir,"data",O_RDWR);
    if (dir!=3 || f!=4 || keep(dir,LOOKUP|STAT) || keep(f,RD|WR|RESIZE|STAT|SEEK|SYNC)) return 10;
    // Distinguish setup I/O errors from the later directory permission test.
    if (fstat(f,&st)) return 11;
    if (st.st_size!=8) return 90;
    if (write(f,"M",1)!=1) return errno==EIO ? 91 : 92;
    if (ftruncate(f,8)) return errno==EIO ? 93 : 94;
    if (fsync(f)) return 95;
    if (fdatasync(f)) return 96;
    if (lseek(f,0,0)) return 97;
    BAD(keep(2,0),EBADF,12);
    BAD(keep(32,0),EBADF,12);
    BAD(keep(0x100000004L,0),EBADF,12);
    BAD(keep(f,256),EINVAL,13);
    BAD(keep(f,~0UL),EINVAL,13);
    BAD(keep(f,RD|MAP),EPERM,14);
    if (keep(dir,STAT) || fstat(dir,&st)) return 15;
    BAD(openat(dir,"data",0),EACCES,16);
    BAD(mkdirat(dir,"bad",0700),EACCES,17);
    BAD(unlinkat(dir,"data",0),EACCES,18);
    BAD(renameat(AT_FDCWD,"data",dir,"bad"),EACCES,19);
    BAD(renameat(dir,"data",AT_FDCWD,"bad"),EACCES,80);
    BAD(symlinkat("data",dir,"link"),EACCES,81);
    BAD(readlinkat(dir,"link",&b,1),EACCES,82);
    BAD(openat(dir,"new",O_CREAT|O_WRONLY,0600),EACCES,83);
    BAD(openat(dir,"data",O_TRUNC|O_WRONLY),EACCES,84);
    if (keep(f,RD|STAT|SEEK)) return 20;
    BAD(write(f,"!",1),EACCES,21);
    BAD(ftruncate(f,0),EACCES,22);
    BAD(fsync(f),EACCES,23);
    BAD(fdatasync(f),EACCES,24);
    BAD(keep(f,RD|WR),EPERM,25);
    if (lseek(f,0,SEEK_CUR)!=0 || fstat(f,&st) || st.st_size!=8 || read(f,&b,1)!=1 || b!='M') return 26;
    if (keep(f,SEEK)) return 27;
    BAD(fstat(f,&st),EACCES,28);
    BAD(read(f,&b,1),EACCES,29);
    if (b!='M' || lseek(f,0,SEEK_CUR)!=1 || keep(f,0)) return 30;
    BAD(lseek(f,0,0),EACCES,31);
    if (close(f)) return 32;
    BAD(keep(f,0),EBADF,33);
    if (openat(AT_FDCWD,"data",O_WRONLY)!=f) return 34;
    BAD(keep(f,RD),EPERM,35);
    BAD(read(f,&b,1),EBADF,36);
    if (close(f) || openat(AT_FDCWD,"data",O_RDONLY)!=f) return 37;
    BAD(keep(f,WR),EPERM,38);
    BAD(write(f,"!",1),EBADF,39);
    BAD(ftruncate(f,0),EBADF,39);
    return (read(f,&b,1)==1 && b=='M' && !close(f) && !close(dir)) ? 0 : 40;
}

static int after_exec(void) {
    char b='?';
    BAD(keep(4,0),EBADF,41);
    BAD(read(3,&b,1),EACCES,42);
    BAD(keep(3,RD),EPERM,43);
    return b=='?' && !close(3) ? 0 : 44;
}

static int avfs(void) {
    int f=openat(AT_FDCWD,"data",0);
    int other=openat(AT_FDCWD,"data",O_CLOEXEC);
    struct stat st;
    char b='?';
    if (f!=3 || other!=4 || fstat(f,&st) || st.st_size!=8) return 50;
    char *p=mmap(0,4096,PROT_READ,MAP_PRIVATE,f,0);
    if (p==MAP_FAILED || *p!='M' || munmap(p,4096)) return 51;
    if (keep(f,RD|SEEK)) return 52;
    if (mmap(0,4096,PROT_READ,MAP_PRIVATE,f,0)!=MAP_FAILED || errno!=EACCES) return 53;
    if (keep(other,MAP)) return 54;
    if (mmap(0,4096,PROT_READ,MAP_PRIVATE,other,0)!=MAP_FAILED || errno!=EACCES) return 55;
    BAD(fstat(f,&st),EACCES,56);
    BAD(read(other,&b,1),EACCES,57);
    if (b!='?') return 58;
    int child=syscall(SYS_fork);
    if (child<0) return 59;
    if (!child) {
        if (keep(f,STAT)!=-1 || errno!=EPERM || keep(f,SEEK)) _exit(60);
        if (read(f,&b,1)!=-1 || errno!=EACCES) _exit(61);
        _exit(0);
    }
    int status;
    if (waitpid(child,&status,0)!=child || status!=0) return 62;
    if (read(f,&b,1)!=1 || b!='M' || keep(f,0)) return 63;
    char *bad[]={"bad",0}, *args[]={"self","after",0};
    BAD(execve("bad",bad,0),ENOEXEC,64);
    BAD(read(f,&b,1),EACCES,65);
    execve("self",args,0);
    return 66;
}

static int image(void) {
    char b=0;
    int f=openat(AT_FDCWD,"image",O_RDONLY);
    if (f!=3 || read(f,&b,1)!=1 || b!='I' || keep(f,0)) return 70;
    BAD(read(f,&b,1),EACCES,71);
    return b=='I' && !close(f) ? 0 : 72;
}

int main(int argc,char **argv) {
    if (argc!=2) return 1;
    switch (argv[1][0]) {
        case '.': return disk();
        case 'i': return image();
        case 'a': return after_exec();
        case 'v': return avfs();
        default: return 2;
    }
}
