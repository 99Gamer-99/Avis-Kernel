#include <fcntl.h>
#include <errno.h>
#include <unistd.h>
#include <string.h>
#define FILE_MAX (2*1024*1024)
int main(void) {
    int a=openat(AT_FDCWD,"tmp/quota",O_CREAT|O_RDWR,0600);
    int b=openat(AT_FDCWD,"tmp/control",O_CREAT|O_RDWR,0600);
    int c=openat(AT_FDCWD,"tmp/extra",O_CREAT|O_RDWR,0600);
    if(a<0 || b<0 || c<0 || write(b,"safe",4)!=4 || ftruncate(a,FILE_MAX)) return 2;
    int rc=ftruncate(a,FILE_MAX+1);
    int bad=rc!=-1 || errno!=EFBIG;
    if(ftruncate(b,FILE_MAX)) return 4;
    if(write(c,"x",1)!=-1 || errno!=ENOSPC) bad=5;
    if(ftruncate(c,1)!=-1 || errno!=ENOSPC) bad=6;
    if(symlinkat("target",AT_FDCWD,"tmp/full")!=-1 || errno!=ENOSPC) bad=9;
    char buf[4];
    if(lseek(b,0,0) || read(b,buf,4)!=4 || memcmp(buf,"safe",4)) return 7;
    if(ftruncate(a,0) || write(c,"x",1)!=1 || lseek(b,0,0) ||
       read(b,buf,4)!=4 || memcmp(buf,"safe",4)) return 8;
    if(close(a) || close(b) || close(c) || unlinkat(AT_FDCWD,"tmp/control",0) ||
       unlinkat(AT_FDCWD,"tmp/quota",0) || unlinkat(AT_FDCWD,"tmp/extra",0)) return 3;
    return bad;
}
