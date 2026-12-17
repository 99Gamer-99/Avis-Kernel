#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

static int error(void) {
    int e = errno;
    char message[32];
    int n = snprintf(message, sizeof message, "hata=%d\n", e);
    if (n > 0 && n < (int)sizeof message) write(2, message, n);
    return 1;
}

#include <sys/stat.h>
#include <string.h>
int main(int argc, char **argv) {
    if (argc<2) { errno=EINVAL; return error(); }
    int dir = openat(AT_FDCWD,argv[1],O_DIRECTORY);
    if (dir<0) return error();
    int check = argc>2 && !strcmp(argv[2],"read");
    char buf[32];
    if (!check) {
        if (mkdirat(dir,"sub",0755)) return error();
        int fd=openat(dir,"sub/a",O_WRONLY|O_CREAT|O_EXCL,0644);
        if (fd<0 || write(fd,"old",3)!=3 || ftruncate(fd,1) || close(fd)) return error();
        fd=openat(dir,"sub/a",O_WRONLY|O_TRUNC);
        if (fd<0 || write(fd,"Mer",3)!=3 || close(fd)) return error();
        fd=openat(dir,"sub/a",O_WRONLY|O_APPEND);
        if (fd<0 || write(fd,"haba\n",5)!=5 || fsync(fd) || close(fd)) return error();
        if (renameat(dir,"sub/a",dir,"data") || symlinkat("data",dir,"link")) return error();
        ssize_t k=readlinkat(dir,"link",buf,sizeof buf);
        if (k<0) return error();
        if (k!=4 || memcmp(buf,"data",4)) { errno=EIO; return error(); }
        if (unlinkat(dir,"link",0) || unlinkat(dir,"sub",AT_REMOVEDIR)) return error();
    }
    int fd=openat(dir,"data",O_RDONLY);
    if (fd<0) return error();
    ssize_t n=read(fd,buf,sizeof buf);
    if (n<0 || write(1,buf,n)!=n || close(fd) || close(dir)) return error();
    return 0;
}

