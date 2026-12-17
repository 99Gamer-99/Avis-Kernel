/* Avis-only limits. Never request a raw socket on the host. */
#include <sys/socket.h>
#include <netinet/in.h>
#include <unistd.h>
#include <errno.h>
#include <sys/syscall.h>
int main(int argc, char **argv) {
    for (int i=0; i<100; ++i) {
        int f=socket(AF_INET, SOCK_STREAM, 0);
        if(f<0 || close(f) || close(f)!=-1 || errno!=EBADF) return 1;
    }
    /* Exercise the same listener after each pair of connected sockets closes.
     * Linux selects its own loopback port. No DNS or external route is used. */
    int listener=socket(AF_INET,SOCK_STREAM,0);
    struct sockaddr_in endpoint={.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    socklen_t len=sizeof endpoint;
    if(listener<0 || bind(listener,(void *)&endpoint,len) ||
       getsockname(listener,(void *)&endpoint,&len) || len!=sizeof endpoint ||
       !endpoint.sin_port || listen(listener,1)) return 12;
    for(unsigned char i=0; i<50; ++i) {
        int client=socket(AF_INET,SOCK_STREAM,0);
        if(client<0 || connect(client,(void *)&endpoint,len)) return 13;
        if(argc>=2 && i==0) {
            int extra=socket(AF_INET,SOCK_STREAM,0);
            if(extra<0 || connect(extra,(void *)&endpoint,len)!=-1 ||
               errno!=ECONNREFUSED || close(extra)) return 14;
        }
        int conn=accept(listener,0,0);
        unsigned char value=0;
        if(conn<0 || write(client,&i,1)!=1 || read(conn,&value,1)!=1 || value!=i ||
           close(client) || read(conn,&value,1)!=0 || close(conn)) return 15;
    }
    if(close(listener)) return 16;
    if(argc<2) return 0;
    if(socket(AF_INET, SOCK_RAW, 0)!=-1 || errno!=EPERM) return 2;
    if(socket(AF_INET6, SOCK_STREAM, 0)!=-1 || errno!=EAFNOSUPPORT) return 3;
    int f=socket(AF_INET, SOCK_DGRAM, 0), g=socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in a={.sin_family=AF_INET,.sin_port=htons(9000),.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    if(bind(f,(void *)&a,16)) return 4;
    if(bind(g,(void *)&a,16)!=-1 || errno!=EADDRINUSE) return 5;
    if(sendto(g,"a",513,0,(void *)&a,16)!=-1 || errno!=EMSGSIZE) return 6;
    if(syscall(SYS_sendto,g,1,1,0,&a,16)!=-1 || errno!=EFAULT) return 7;
    if(sendto(g,"a",1,0,(void *)&a,16)!=1 || sendto(g,"b",1,0,(void *)&a,16)!=-1 || errno!=EAGAIN) return 8;
    char b;
    if(read(f,&b,1)!=1 || b!='a') return 9;
    for(int i=0; i<6; ++i) if(socket(AF_INET, SOCK_STREAM, 0)<0) return 10;
    if(socket(AF_INET, SOCK_STREAM, 0)!=-1 || errno!=ENOBUFS) return 11;
    return 0;
}
