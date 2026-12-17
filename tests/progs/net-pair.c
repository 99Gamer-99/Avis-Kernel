#include <arpa/inet.h>
#include <unistd.h>
#include <string.h>

int main(void) {
    struct sockaddr_in a={.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    socklen_t len=sizeof a;
    int listener=socket(AF_INET,SOCK_STREAM,0),c[2],s[2];
    if(listener<0 || bind(listener,(void*)&a,len) || getsockname(listener,(void*)&a,&len)
        || listen(listener,2)) return 1;
    for(int i=0;i<2;i++) {
        c[i]=socket(AF_INET,SOCK_STREAM,0);
        if(c[i]<0 || connect(c[i],(void*)&a,len)) return 2;
        s[i]=accept(listener,0,0);
        if(s[i]<0) return 3;
    }
    for(int k=0;k<20;k++) {
        for(int i=0;i<2;i++) {
            char x='a'+i+k;
            if(write(c[i],&x,1)!=1) return 4;
        }
        for(int i=1;i>=0;i--) {
            char v;
            if(read(s[i],&v,1)!=1 || v!='a'+i+k) return 5;
            v-=32;
            if(write(s[i],&v,1)!=1) return 6;
        }
        for(int i=0;i<2;i++) {
            char v;
            if(read(c[i],&v,1)!=1 || v!='A'+i+k) return 7;
        }
    }
    if(close(c[0]) || close(s[0]) || write(s[1],"alive",5)!=5) return 8;
    char text[5];
    if(read(c[1],text,5)!=5 || memcmp(text,"alive",5)) return 9;
    if(close(s[1]) || read(c[1],text,1)!=0 || close(c[1]) || close(listener)) return 10;
    return write(1,"OK\n",3)!=3;
}
