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

#include <arpa/inet.h>
#include <stdlib.h>
#include <string.h>
int main(int argc,char **argv) {
    int port=argc>1 ? atoi(argv[1]) : 0;
    if (port<=0 || port>65535) { errno=EINVAL; return error(); }
    struct sockaddr_in dst={.sin_family=AF_INET,.sin_port=htons(port)};
    dst.sin_addr.s_addr=htonl(argc==3 && !strcmp(argv[2],"guest") ? 0x0a000202 : INADDR_LOOPBACK);
    int fd=socket(AF_INET,SOCK_STREAM,0);
    if (fd<0 || connect(fd,(void *)&dst,sizeof dst)) return error();
    const char req[]="GET / HTTP/1.0\r\nHost: localhost\r\n\r\n";
    if (write(fd,req,sizeof req-1)!=sizeof req-1) return error();
    char b[4096];
    unsigned end=0;
    for (int i=0;i<4096 && end!=0x0d0a0d0a;i++) {
        if (read(fd,b,1)!=1) { errno=EIO; return error(); }
        end=(end<<8)|(unsigned char)b[0];
    }
    if (end!=0x0d0a0d0a) { errno=EIO; return error(); }
    for (;;) {
        ssize_t n=read(fd,b,sizeof b);
        if (n<0) return error();
        if (!n) break;
        if (write(1,b,n)!=n) return error();
    }
    return close(fd) ? error() : 0;
}

