#include <errno.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

/* Same descriptor number after reopen must not share the old cursor. */
int main(int argc, char **argv) {
    int fd = openat(AT_FDCWD, "data", O_RDONLY);
    char ch;
    if (fd < 0 || read(fd, &ch, 1) != 1 || ch != 'M') return 1;
    volatile unsigned char *v = mmap(0, 3*4096, PROT_READ|PROT_WRITE,
                                     MAP_PRIVATE|MAP_ANONYMOUS, -1, 0);
    if (v == MAP_FAILED) return 2;
    v[0] = 17;
    v[8192] = 42;
    if (munmap((void *)(v+4096), 4096) || mprotect((void *)(v+8192),4096,PROT_NONE)) return 3;
    pid_t child = fork();
    if (child < 0) return 4;
    if (!child) {
        if (v[0] != 17) _exit(5);
        if (read(fd,(void *)(v+8192),1)!=-1 || errno!=EFAULT) _exit(16);
        v[0] = 90;
        if (mprotect((void *)(v+8192),4096,PROT_READ) || v[8192] != 42) _exit(6);
        if (mmap((void *)(v+4096),4096,3,MAP_FIXED_NOREPLACE|MAP_PRIVATE|MAP_ANONYMOUS,-1,0)!=v+4096) _exit(7);
        if (read(fd,&ch,1)!=1 || ch!='e' || close(fd)) _exit(8);
        if (argc == 2 && argv[1][0] == '.' &&
            (unlinkat(AT_FDCWD,"data",0)!=-1 || errno!=EBUSY)) _exit(17);
        if (openat(AT_FDCWD,"data",O_RDONLY)!=fd || lseek(fd,5,SEEK_SET)!=5) _exit(9);
        if (argc == 2 && argv[1][0] == 'x') {
            char *args[]={"tiny", "42", 0}, *env[]={0};
            if (execve("bad",args,env)!=-1 || errno!=ENOEXEC || v[0]!=90) _exit(10);
            execve("tiny",args,env);
            _exit(11);
        }
        _exit(42);
    }
    int status;
    if (waitpid(child,&status,0)!=child || !WIFEXITED(status)) return 12;
    if (WEXITSTATUS(status)!=42) return WEXITSTATUS(status)+20;
    if (v[0]!=17 || mprotect((void *)(v+8192),4096,PROT_READ) || v[8192]!=42) return 13;
    if (read(fd,&ch,1)!=1 || ch!='r') return 14;
    if (close(fd) || munmap((void *)v,4096) || munmap((void *)(v+8192),4096)) return 15;
    return write(1,"OK\n",3)!=3;
}
