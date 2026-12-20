#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#define REJECT(expr,err,id) do { if ((expr)!=-1 || errno!=(err)) return (id); } while(0)
#define QUERY(path,bits) syscall(SYS_access,path,(long)(bits))
#define MODE(path,bits) syscall(SYS_chmod,path,(long)(bits))
#define ATQUERY(d,path,bits) syscall(SYS_faccessat,d,path,(long)(bits))
#define ATMODE(d,path,bits) syscall(SYS_fchmodat,d,path,(long)(bits))

static int masks(const char *path, int rights) {
    /* Observe both directions even when a mode grants one bit and loses another. */
    int lost=0, granted=0;
    for (int want=0;want<8;want++) {
        long rc=QUERY(path,want);
        if ((rights & want)==want) {
            if (rc!=0) lost=1;
        } else if (rc!=-1 || errno!=EACCES) granted=1;
    }
    if (granted) return 11;
    if (lost) return 10;
    return 0;
}

static int matrix(void) {
    int offset=getuid()==1000 ? 0 : (getgid()==1000 ? 3 : 5);
    for (int i=0;i<8;i++) {
        int bits=(i+offset)&7;
        char name[]={'f','0'+i,0};
        int code=masks(name,bits);
        if (code) return code;
        const int needs[]={R_OK,W_OK,R_OK|W_OK};
        for (int flag=0;flag<3;flag++) {
            if ((bits & needs[flag])==needs[flag]) {
                int f=openat(AT_FDCWD,name,flag);
                if (f<3 || close(f)) return 12;
            } else REJECT(openat(AT_FDCWD,name,flag),EACCES,13);
        }
        char *args[]={name,0};
        REJECT(execve(name,args,0),(bits&X_OK) ? ENOEXEC : EACCES,14);
        if (offset) REJECT(MODE(name,0777),EPERM,15);
    }
    return 0;
}

static int owner(void) {
    struct stat st;
    int d=openat(AT_FDCWD,".",O_DIRECTORY);
    int f=openat(d,"data",O_RDONLY);
    if (d!=3 || f!=4 || ATQUERY(d,"data",R_OK|W_OK) || QUERY("data",F_OK)) return 20;
    REJECT(QUERY("data",8),EINVAL,21);
    REJECT(ATQUERY(d,"data",0x100000001UL),EINVAL,22);
    REJECT(MODE("data",01000),EINVAL,23);
    REJECT(MODE("data",04777),EINVAL,23);
    REJECT(ATMODE(d,"data",0x1000001ffUL),EINVAL,24);
    REJECT(ATMODE(d,"absent",0600),ENOENT,25);
    REJECT(MODE(".",0700),EPERM,26);
    REJECT(QUERY((void *)1,0),EFAULT,27);
    REJECT(MODE((void *)1,0600),EFAULT,28);
    REJECT(ATMODE(32,"data",0600),EBADF,29);
    if (ATMODE(d,"data",0)) return 30;
    if (fstat(f,&st) || (st.st_mode&0777)!=0 || st.st_size!=8) return 31;
    char b=0;
    if (read(f,&b,1)!=1 || b!='M' || close(f)) return 32;
    REJECT(openat(d,"data",O_RDONLY),EACCES,33);
    REJECT(openat(d,"data",O_WRONLY|O_TRUNC),EACCES,34);
    if (masks("data",0)) return 35;
    if (syscall(0x4157,d,8)) return 36;
    REJECT(ATQUERY(d,"data",F_OK),EACCES,37);
    REJECT(ATMODE(d,"data",0777),EACCES,38);
    if (close(d) || MODE("data",0641)) return 39;
    if (masks("data",6)) return 40;
    return 0;
}

static int foreign(void) {
    int bits=getgid()==1000 ? 4 : 1;
    int code=masks("data",bits);
    if (code) return code;
    REJECT(MODE("data",0777),EPERM,41);
    REJECT(ATMODE(AT_FDCWD,"data",0000),EPERM,42);
    REJECT(openat(AT_FDCWD,"data",O_WRONLY|O_TRUNC),EACCES,43);
    return 0;
}

static int temporary(void) {
    if (masks("image",4)) return 51;
    REJECT(MODE("image",0600),EROFS,52);
    if (mkdirat(AT_FDCWD,"tmp/dir",0700)) return 53;
    if (MODE("tmp/dir",0600)) return 54;
    REJECT(openat(AT_FDCWD,"tmp/dir/f",O_CREAT|O_RDWR,0600),EACCES,55);
    if (MODE("tmp/dir",0500)) return 56;
    int unexpected=openat(AT_FDCWD,"tmp/dir/f",O_CREAT|O_RDWR,0600);
    if (unexpected!=-1 || errno!=EACCES) {
        /* Preserve the permission failure across the independent tmp leak check. */
        if (MODE("tmp/dir",0700)) return 66;
        if (unexpected>=0 && (close(unexpected) || unlinkat(AT_FDCWD,"tmp/dir/f",0))) return 67;
        if (unlinkat(AT_FDCWD,"tmp/dir",AT_REMOVEDIR)) return 68;
        return 57;
    }
    if (MODE("tmp/dir",0777) || masks("tmp/dir",7)) return 58;
    int f=openat(AT_FDCWD,"tmp/dir/f",O_CREAT|O_RDWR,0600);
    if (f<3 || close(f) || symlinkat("f",AT_FDCWD,"tmp/dir/link")) return 59;
    if (MODE("tmp/dir/link",0400) || masks("tmp/dir/f",4)) return 60;
    if (unlinkat(AT_FDCWD,"tmp/dir/link",0) || unlinkat(AT_FDCWD,"tmp/dir/f",0) ||
        unlinkat(AT_FDCWD,"tmp/dir",AT_REMOVEDIR)) return 61;
    return 0;
}

int main(int argc,char **argv) {
    if (argc==3) return matrix();
    if (argc!=2) return 1;
    if (argv[1][0]=='.') return getuid()==1000 ? owner() : foreign();
    if (argv[1][0]=='i') return temporary();
    if (masks("data",4) || masks("run",5) || masks(".",5)) return 62;
    REJECT(MODE("data",0600),EROFS,63);
    REJECT(ATMODE(AT_FDCWD,"run",0),EROFS,64);
    REJECT(ATQUERY(AT_FDCWD,"absent",0),ENOENT,65);
    return 0;
}
