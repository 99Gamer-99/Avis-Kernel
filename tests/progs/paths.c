#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <stdint.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>

_Static_assert(sizeof(struct open_how)==24,"openat2 ABI");
#define DENY(expr,err,id) do { if ((expr)!=-1 || errno!=(err)) return (id); } while(0)
#define CALL(d,p,h,n) syscall(SYS_openat2,d,p,h,(long)(n))
#define BELOW RESOLVE_BENEATH
#define ROOT RESOLVE_IN_ROOT
#define DIRECT RESOLVE_NO_SYMLINKS

static int get(int dir, const char *path, unsigned long resolve, unsigned long flags, unsigned long mode) {
    struct open_how how={.resolve=resolve,.flags=flags,.mode=mode};
    return CALL(dir,path,&how,sizeof(how));
}

static int byte(int f,char expected) {
    char c=0;
    return f>=3 && read(f,&c,1)==1 && c==expected && !close(f);
}

static int creation(int d) {
    const unsigned flags=O_CREAT|O_EXCL|O_RDWR;
    DENY(get(d,"../fresh",BELOW,flags,0600),EXDEV,60);
    DENY(get(d,"/fresh",BELOW,flags,0600),EXDEV,61);
    DENY(get(d,"up",BELOW,O_WRONLY|O_TRUNC,0),EXDEV,62);
    DENY(get(d,"abs",ROOT|DIRECT,O_WRONLY|O_TRUNC,0),ELOOP,63);
    DENY(get(d,"local",0,flags,0600),EEXIST,64);
    DENY(get(d,"fresh",ROOT,flags,04777),EINVAL,65);
    int f=get(d,"/fresh",ROOT,flags,0600);
    if (f<3 || write(f,"F",1)!=1 || close(f)) return 66;
    DENY(openat(AT_FDCWD,"fresh",O_RDONLY),ENOENT,67);
    if (!byte(openat(d,"fresh",O_RDONLY),'F')) return 68;
    if (!byte(openat(d,"key",0),'I') || !byte(openat(AT_FDCWD,"key",0),'O')) return 69;
    return close(d)!=0 ? 70 : 0;
}

static int options(int d) {
    struct open_how how={.resolve=BELOW};
    DENY(CALL(d,"key",&how,23),EINVAL,31);
    DENY(CALL(d,"key",&how,25),E2BIG,32);
    DENY(CALL(d,"key",&how,~0UL),E2BIG,32);
    DENY(CALL(d,"key",(void *)1,24),EFAULT,33);
    DENY(CALL(d,(void *)1,&how,24),EFAULT,34);
    DENY(get(d,"",0,0,0),ENOENT,35);
    DENY(get(d,"key",ROOT|BELOW,0,0),EINVAL,36);
    DENY(get(d,"key",1UL<<40,0,0),EINVAL,37);
    DENY(get(d,"key",0,1UL<<40,0),EINVAL,38);
    DENY(get(d,"key",0,0,0600),EINVAL,39);
    DENY(get(32,"/key",ROOT,0,0),EBADF,40);
    int reg=get(d,"key",0,0,0);
    if (reg<3) return 41;
    DENY(get(reg,"key",BELOW,0,0),ENOTDIR,42);
    if (close(reg)) return 43;
    char *pages=mmap(0,8192,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
    if (pages==MAP_FAILED) return 44;
    struct open_how *edge=(void *)(pages+4096-16);
    *edge=how;
    if (!byte(CALL(d,"key",edge,24),'I')) return 45;
    if (munmap(pages+4096,4096)) return 46;
    DENY(CALL(d,"key",edge,24),EFAULT,47);
    if (munmap(pages,4096)) return 48;
    if (syscall(0x4157,d,8)) return 49;
    DENY(get(d,"/key",ROOT,0,0),EACCES,50);
    DENY(get(d,"key",BELOW,0,0),EACCES,51);
    return close(d)!=0 ? 52 : 0;
}

int main(int argc,char **argv) {
    int d=openat(AT_FDCWD,"box",O_DIRECTORY);
    if (d!=3) return 1;
    if (argc==3) return creation(d);
    if (argc!=2) return 2;
    if (!byte(openat(d,"../key",0),'O') || !byte(get(d,"/key",0,0,0),'O')) return 3;
    if (!byte(get(d,"key",BELOW|DIRECT,0,0),'I')) return 4;
    if (!byte(get(d,"./local",BELOW,0,0),'I')) return 5;
    if (!byte(get(d,"dir//key",BELOW,O_NOFOLLOW,0),'I')) return 6;
    DENY(get(d,"../key",BELOW,0,0),EXDEV,7);
    DENY(get(d,"/key",BELOW,0,0),EXDEV,8);
    DENY(get(d,"up",BELOW,0,0),EXDEV,9);
    DENY(get(d,"abs",BELOW,0,0),EXDEV,10);
    DENY(get(d,"local",DIRECT,0,0),ELOOP,11);
    DENY(get(d,"dir/key",DIRECT|BELOW,0,0),ELOOP,12);
    DENY(openat(d,"local",O_NOFOLLOW),ELOOP,13);
    DENY(get(d,"local",0,O_NOFOLLOW,0),ELOOP,14);
    if (!byte(get(d,"/key",ROOT,0,0),'I')) return 15;
    if (!byte(get(d,"../key",ROOT,0,0),'I')) return 16;
    if (!byte(get(d,"abs",ROOT,0,0),'I')) return 17;
    if (!byte(get(d,"up",ROOT,0,0),'I')) return 18;
    if (!byte(get(d,"//dir/../../key",ROOT,0,0),'I')) return 19;
    DENY(get(d,"key/",BELOW,0,0),ENOTDIR,20);
    DENY(get(d,"key/../key",BELOW,0,0),ENOTDIR,21);
    return options(d);
}
