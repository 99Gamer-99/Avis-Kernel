#include <unistd.h>
#include <sys/wait.h>
#include <errno.h>
int main(void) {
    char *args[]={"hello-dyn","42",0}, *env[]={0};
    if(execve("invalid",args,env)!=-1 || errno!=ENOEXEC) return 1;
    int pid=fork();
    if(pid<0) return 2;
    if(!pid) { execve("hello-dyn",args,env); _exit(3); }
    int status;
    if(waitpid(pid,&status,0)!=pid || status!=42*256) return 4;
    return write(1,"parent\n",7)!=7;
}
