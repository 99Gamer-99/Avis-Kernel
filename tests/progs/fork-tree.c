#include <sys/wait.h>
#include <stdio.h>
#include <unistd.h>
static volatile int shared = 11;
int main(void) {
    pid_t parent = getpid(), child[3];
    for (int i=0; i<3; ++i) {
        child[i] = fork();
        if (child[i]<0) return 1;
        if (!child[i]) {
            shared = i;
            for (volatile unsigned j=0; j<100000; ++j) {}
            if (getppid()!=parent || getpid()==parent) _exit(90);
            _exit(10+i);
        }
    }
    for (int i=0; i<3; ++i) {
        int s;
        if (waitpid(child[i],&s,0)!=child[i] || !WIFEXITED(s) ||
            WEXITSTATUS(s)!=10+i || shared!=11) return 2;
        char line[48];
        int n = snprintf(line,sizeof line,"child %d pid %d\n",i,child[i]);
        if (write(1,line,n)!=n) return 91;
    }
    return write(1,"10 11 12\n",9)!=9;
}

