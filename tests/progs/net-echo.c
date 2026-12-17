#include <arpa/inet.h>
#include <sys/wait.h>
#include <unistd.h>
#include <string.h>
static int test(int type) {
    int udp = type == SOCK_DGRAM;
    int server=socket(AF_INET,type,0);
    struct sockaddr_in sa={.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    socklen_t len=sizeof sa;
    if (server<0 || bind(server,(void *)&sa,len) || getsockname(server,(void *)&sa,&len)) return 1;
    if (!udp && listen(server,2)) return 2;
    const char *word=udp ? "UDP\n" : "TCP\n";
    char buf[4];
    pid_t p=fork();
    if (p<0) return 3;
    if (!p) {
        close(server);
        int c=socket(AF_INET,type,0);
        if (c<0 || connect(c,(void *)&sa,len) || send(c,word,4,0)!=4 ||
            recv(c,buf,4,MSG_WAITALL)!=4 || memcmp(buf,word,4) || write(1,buf,4)!=4) _exit(4);
        close(c);
        _exit(0);
    }
    int fd=udp ? server : accept(server,NULL,NULL);
    if (fd<0) return 5;
    if (udp) {
        if (recvfrom(fd,buf,4,0,(void *)&sa,&len)!=4 || sendto(fd,buf,4,0,(void *)&sa,len)!=4) return 6;
    } else {
        if (recv(fd,buf,4,MSG_WAITALL)!=4 || send(fd,buf,4,0)!=4) return 7;
        close(fd);
    }
    close(server);
    int status;
    return waitpid(p,&status,0)!=p || status;
}
int main(void) { return test(SOCK_STREAM) || test(SOCK_DGRAM); }

