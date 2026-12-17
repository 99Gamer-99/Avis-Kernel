#include <arpa/inet.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Connected UDP echo, with an odd-length payload for checksum padding. */
int main(int argc, char **argv) {
    if (argc<2) return 1;
    int port=atoi(argv[1]);
    if (port<1024 || port>65535) return 2;
    struct sockaddr_in addr={.sin_family=AF_INET,.sin_port=htons(port)};
    addr.sin_addr.s_addr=htonl(argc==3 && !strcmp(argv[2],"guest") ? 0x0a000202 : INADDR_LOOPBACK);
    int fd=socket(AF_INET,SOCK_DGRAM,0);
    if (fd<0 || connect(fd,(void *)&addr,sizeof addr)) return 3;
    static const char text[]="Avis UDP\n";
    char r[32];
    int n=sizeof text-1;
    if (write(fd,text,n)!=n || read(fd,r,sizeof r)!=n || memcmp(text,r,n) ||
        write(1,r,n)!=n || close(fd)) return 4;
    return 0;
}
