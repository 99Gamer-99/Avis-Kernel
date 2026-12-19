/* Only for private AD03 images. Each scenario is selected by a seed file. */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define MiB 1048576
#define BIG (MiB+17)
#define FAILS(expr, code) ((expr) == -1 && errno == (code))
static unsigned char *buf;

static void pattern(size_t n) {
    for (size_t i=0;i<n;i++) buf[i]=(unsigned char)(17*i+(i>>8)+(i>>16));
}
static int matches(size_t n, int patch) {
    for (size_t i=0;i<n;i++) {
        unsigned char want=(unsigned char)(17*i+(i>>8)+(i>>16));
        if (patch && i>=65533 && i<65540) want="updated"[i-65533];
        if (buf[i]!=want) return 0;
    }
    return 1;
}
static int files(int reading) {
    const size_t sizes[]={16384,65536,262144,BIG};
    for (int i=0;i<4;i++) {
        char name[]={'f','0'+i,0};
        size_t n=sizes[i];
        int f=openat(AT_FDCWD,name,reading?O_RDONLY:O_CREAT|O_RDWR,0600);
        if (f<0) return 10+i;
        if (!reading) {
            pattern(n);
            if (write(f,buf,n)!=(ssize_t)n) return 14+i;
            if (i==3 && (lseek(f,65533,SEEK_SET)!=65533 || write(f,"updated",7)!=7)) return 18;
        } else {
            struct stat st;
            if (fstat(f,&st) || st.st_size!=(off_t)n || st.st_blocks!=(off_t)((n+511)/512)) return 19;
            memset(buf,0,n);
            if (read(f,buf,n+1)!=(ssize_t)n || read(f,buf,1)) return 27;
            if (!matches(n,i==3)) {
                /* Report fallback only for an exact, unpatched snapshot. */
                if (i==3 && !matches(n,0)) return 28;
                return 20+i;
            }
            if (i==3 && (lseek(f,-5,SEEK_END)!=BIG-5 || read(f,buf,7)!=5)) return 24;
        }
        if (close(f)) return 25;
    }
    if (!reading) return 0;
    char *av[]={"run",NULL},*env[]={NULL};
    execve("run",av,env);
    return 26;
}
static int full(size_t n, int reading) {
    if (n<MiB || n>4*MiB) return 30;
    int f=openat(AT_FDCWD,"all",O_RDWR|O_APPEND);
    if (f<0) return 31;
    if (!reading) {
        pattern(n);
        if (write(f,buf,n-1)!=(ssize_t)n-1 || lseek(f,0,0) || write(f,buf+n-1,1)!=1) return 32;
        if (!FAILS(write(f,"x",1),ENOSPC)) return 33;
        if (!FAILS(ftruncate(f,n+1),ENOSPC)) return 34;
        if (lseek(f,0,0)) return 35;
    }
    memset(buf,0,n);
    if (read(f,buf,n)!=(ssize_t)n || !matches(n,0) || close(f)) return 36;
    if (!reading) return 0;
    f=openat(AT_FDCWD,"all",O_RDWR|O_TRUNC);
    if (f<0 || lseek(f,0,SEEK_END) || close(f)) return 37;
    f=openat(AT_FDCWD,"reuse",O_CREAT|O_RDWR,0600);
    if (f<0 || ftruncate(f,n) || lseek(f,-2,SEEK_END)!=(off_t)n-2 ||
        read(f,buf,2)!=2 || buf[0] || buf[1]) return 38;
    if (ftruncate(f,511) || lseek(f,1025,0)!=1025 || write(f,"x",1)!=1 ||
        lseek(f,0,0) || read(f,buf,1026)!=1026 || buf[1025]!='x') return 39;
    for (int i=0;i<1025;i++) if (buf[i]) return 40;
    if (lseek(f,INT64_MAX-1,0)!=INT64_MAX-1 || !FAILS(write(f,"x",1),ENOSPC) ||
        !FAILS(lseek(f,2,SEEK_CUR),EINVAL)) return 41;
    if (close(f) || unlinkat(AT_FDCWD,"reuse",0)) return 42;
    return 0;
}
int main(int argc,char **argv) {
    (void)argv;
    int f=openat(AT_FDCWD,"mode",O_RDONLY);
    if (f<0) return errno==EIO?5:6;
    uint64_t mode[2];
    if (read(f,mode,sizeof mode)!=sizeof mode || close(f)) return 7;
    if (mode[0]==0) return 0;
    if (mode[0]==5 || mode[0]==6) {
        char *av[]={"run",NULL},*env[]={NULL};
        execve("run",av,env);
        return mode[0]==6 && errno==ENOEXEC?0:55;
    }
    if (mode[0]==7 || mode[0]==8) {
        f=openat(AT_FDCWD,"all",O_RDWR);
        if (f<0) return 56;
        if (mode[0]==7) {
            if (lseek(f,INT64_MAX-1,0)!=INT64_MAX-1 ||
                !FAILS(write(f,"x",1),ENOSPC) || !FAILS(lseek(f,2,SEEK_CUR),EINVAL)) return 57;
            if (!FAILS(ftruncate(f,-1),EINVAL)) return 58;
        } else {
            if (lseek(f,0,SEEK_END)!=(off_t)mode[1]) return 59;
            if (!FAILS(write(f,"x",1),ENOSPC)) return 60;
            if (!FAILS(ftruncate(f,mode[1]+1),ENOSPC)) return 61;
            if (!FAILS(symlinkat("all",AT_FDCWD,"ln"),ENOSPC)) return 62;
        }
        return close(f);
    }
    if (mode[0]==9) {
        f=openat(AT_FDCWD,"all",O_RDWR);
        if (f<0 || ftruncate(f,513) || ftruncate(f,8193)) return 63;
        unsigned char a[8193];
        if (read(f,a,sizeof a)!=sizeof a) return 64;
        for (size_t i=0;i<sizeof a;i++) if (a[i]!=(i<513?123:0)) return 65;
        if (symlinkat("all",AT_FDCWD,"ln") || close(f)) return 66;
        return 0;
    }
    buf=mmap(NULL,4*MiB,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
    if (buf==MAP_FAILED) return 8;
    if (mode[0]==1) return files(argc==3);
    if (mode[0]==2) return full(mode[1],argc==3);
    f=openat(AT_FDCWD,"all",O_RDWR);
    if (f<0) return 50;
    if (mode[0]==4) return FAILS(write(f,"X",1),EIO)?0:51;
    if (argc==3) {
        if (read(f,buf,MiB)!=MiB) return 52;
        for (int i=0;i<MiB;i++) if (buf[i]!=0xaa) return 53;
    } else {
        pattern(MiB);
        if (write(f,buf,MiB)!=MiB) return 54;
    }
    return close(f);
}
