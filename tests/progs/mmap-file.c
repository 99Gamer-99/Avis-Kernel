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

#include <sys/mman.h>
#include <sys/stat.h>
int main(int argc,char **argv) {
    if (argc != 2) { errno = EINVAL; return error(); }
    int fd = openat(AT_FDCWD,argv[1],O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd,&st)) return error();
    if (!st.st_size) return close(fd) ? error() : 0;
    char *p = mmap(NULL,st.st_size,PROT_READ,MAP_PRIVATE,fd,0);
    if (p == MAP_FAILED || close(fd)) return error();
    if (write(1,p,st.st_size) != st.st_size || munmap(p,st.st_size)) return error();
    return 0;
}
