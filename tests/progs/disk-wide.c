#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>
#include <string.h>
int main(int argc,char **argv) {
    (void)argv;
    for (int i=0;i<30;i++) {
        char name[]={'f','0'+i/10,'0'+i%10,0};
        int d=openat(AT_FDCWD,name,O_RDONLY);
        if(d<0) {
            int err=errno;
            if(i!=0) return 10;
            char message[48];
            int n=snprintf(message,sizeof message,"openat(%s) errno=%d\n",name,err);
            if(n<=0 || n>=(int)sizeof message || write(2,message,n)!=n) return 11;
            return 1;
        }
        if(close(d)) return 12;
    }
    int fd=openat(AT_FDCWD,"last",argc==2?O_CREAT|O_RDWR:O_RDONLY,0600);
    if(fd<0) {
        int err=errno;
        char message[48];
        int n=snprintf(message,sizeof message,"openat(last) errno=%d\n",err);
        if(n<=0 || n>=(int)sizeof message || write(2,message,n)!=n) return 11;
        return 2;
    }
    unsigned char a[4096],b[4096];
    for(unsigned i=0;i<sizeof a;i++) a[i]=i*17+(i>>8);
    if(argc==2) {
        if(write(fd,a,sizeof a)!=4096) return 3;
        if(write(fd,a,1)!=-1 || errno!=EFBIG) return 4;
        if(mkdirat(AT_FDCWD,"extra",0700)!=-1 || errno!=ENOSPC) return 5;
        if(lseek(fd,0,0)) return 6;
    }
    ssize_t n=read(fd,b,sizeof b);
    if(close(fd)) return 7;
    if(!n && argc==3) return write(1,"old",3)!=3;
    if(n!=4096 || memcmp(a,b,4096)) return 8;
    char *av[]={"tiny",NULL}, *env[]={NULL};
    execve("tiny",av,env);
    return 9;
}
