#include <unistd.h>
#include <sys/wait.h>
int main(void) {
    if(getpid()!=1) return 1;
    int child=fork();
    if(child) return child==2 ? 23 : 2;
    while(getppid()==1) {}
    if(getpid()!=2 || getppid()!=0) return 3;
    int next=fork(), status;
    if(!next) _exit(17);
    if(next!=3 || waitpid(next,&status,0)!=next || status!=17*256) return 4;
    return write(1,"pid 2 alive\n",12)!=12;
}
