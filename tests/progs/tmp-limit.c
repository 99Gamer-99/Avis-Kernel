#include <fcntl.h>
#include <errno.h>
#include <unistd.h>
int main(void) {
    int fd=openat(AT_FDCWD,"tmp/quota",O_CREAT|O_RDWR,0600);
    if(fd<0 || ftruncate(fd,61440)) return 2;
    int rc=ftruncate(fd,61441);
    int bad=rc!=-1 || errno!=EFBIG;
    if(close(fd) || unlinkat(AT_FDCWD,"tmp/quota",0)) return 3;
    return bad;
}
