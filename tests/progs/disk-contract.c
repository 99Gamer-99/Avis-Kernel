/* Run only in a private, empty build/ directory, or on the test AD01 guest. */
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#define BAD(call,err,n) do { if ((call)!=-1 || errno!=(err)) return (n); } while (0)
int main(int argc, char **argv) {
    if(argc<2) return 1;
    int d=openat(AT_FDCWD,argv[1],O_DIRECTORY);
    if(d<0) return 2;
    umask(0077);
    int f=openat(d,"file",O_RDWR|O_CREAT|O_EXCL,0666);
    if(f<0) return 3;
    struct stat st;
    if(fstat(f,&st) || (st.st_mode&0777)!=0600 || st.st_uid!=getuid() ||
       getuid()!=geteuid() || st.st_gid!=getgid() || getgid()!=getegid()) return 4;
    if(umask(0022)!=0077) return 5;
    BAD(openat(d,"file",O_EXCL|O_CREAT|O_WRONLY,0644),EEXIST,6);
    BAD(openat(d,"file/a",0),ENOTDIR,7);
    BAD(openat(d,"none",0),ENOENT,8);
    BAD(openat(d,".",O_WRONLY),EISDIR,9);
    BAD(write(d,"X",1),EBADF,10);
    BAD(syscall(SYS_write,f,(char *)1,1),EFAULT,11);
    BAD(ftruncate(f,-1),EINVAL,12);
    if(symlinkat("loop",d,"loop")) return 13;
    BAD(openat(d,"loop",0),ELOOP,14);
    if(unlinkat(d,"loop",0)) return 15;
    char longname[257];
    memset(longname,'a',256);
    longname[256]=0;
    BAD(openat(d,longname,0),ENAMETOOLONG,16);
    /* Test the open file's length before a later write can mask O_TRUNC. */
    if(write(f,"old",3)!=3 || close(f)) return 23;
    f=openat(d,"file",O_RDWR|O_TRUNC);
    if(f<0 || fstat(f,&st) || st.st_size!=0) return 24;
    if(mkdirat(d,"sub",0700)) return 25;
    int parent=openat(d,"sub/../file",O_RDONLY);
    if(parent<0 || close(parent) || unlinkat(d,"sub",AT_REMOVEDIR)) return 26;
    if(write(f,"XYZ",3)!=3 || ftruncate(f,1) || ftruncate(f,3)) return 27;
    char back[3]={1,1,1};
    if(lseek(f,0,SEEK_SET)!=0 || read(f,back,3)!=3 || memcmp(back,"X\0\0",3)) return 28;
    if(argc==2) {
        BAD(ftruncate(f,449),EFBIG,17);
        for(char c='a';c<'g';++c) {
            char name[]={c,0};
            if(mkdirat(d,name,0755)) return 18;
        }
        BAD(mkdirat(d,"h",0755),ENOSPC,19);
        if(unlinkat(d,"a",AT_REMOVEDIR) || mkdirat(d,"h",0755)) return 20;
        for(char c='b';c<='h';++c) {
            char name[]={c,0};
            if(c!='g' && unlinkat(d,name,AT_REMOVEDIR)) return 21;
        }
    }
    if(close(f) || unlinkat(d,"file",0) || close(d)) return 22;
    return 0;
}
