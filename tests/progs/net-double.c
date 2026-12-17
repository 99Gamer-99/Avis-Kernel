#include <arpa/inet.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int main(int argc,char **argv) {
    if(argc!=3) return 1;
    struct sockaddr_in dst={.sin_family=AF_INET,.sin_port=htons(atoi(argv[1])),
                            .sin_addr.s_addr=htonl(0x0a000202)};
    int f[3];
    for(int i=0;i<3;i++){
        f[i]=socket(AF_INET,SOCK_STREAM,0);
        if(f[i]<0) return 2;
        int ret=connect(f[i],(void *)&dst,sizeof dst);
        if(i==2) {
            if(ret!=-1 || errno!=EBUSY || close(f[i])) return 3;
        } else if(ret) return 4;
    }
    char req[]="GET /0 HTTP/1.0\r\n\r\n";
    for(int i=0;i<2;i++){
        req[5]='0'+i;
        if(write(f[i],req,sizeof req-1)!=sizeof req-1) return 5;
    }
    for(int i=0;i<2;i++){
        char want[]="HTTP/1.0 200 OK\r\nContent-Length: 1\r\n\r\nA", buf[sizeof want];
        want[sizeof want-2]+=i;
        unsigned n=0;
        while(n<sizeof buf){
            ssize_t z=read(f[i],buf+n,sizeof buf-n);
            if(z<0) return 6;
            if(!z) break;
            n+=z;
        }
        if(n!=sizeof want-1 || memcmp(buf,want,n) || close(f[i])) return 7;
    }
    return write(1,"AB\n",3)!=3;
}
