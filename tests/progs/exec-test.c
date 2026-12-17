#include <unistd.h>
#include <sys/wait.h>
#include <errno.h>
int main(void) {
    char *args[]={"hello-libc","42",0}, *env[]={0};
    if (execve("absent",args,env)!=-1 || errno!=ENOENT) return 1;
    pid_t pid = fork();
    if (pid<0) return 2;
    if (!pid) { execve("hello-libc",args,env); _exit(3); }
    int s;
    return waitpid(pid,&s,0)!=pid || !WIFEXITED(s) || WEXITSTATUS(s)!=42;
}

