/* Exercise actual process credentials and the ELF entry vector independently. */
#include <errno.h>
#include <fcntl.h>
#include <sys/auxv.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#define DENY(expr, err, code) do { if ((expr)!=-1 || errno!=(err)) return (code); } while (0)

static int credentials(unsigned u, unsigned g) {
    if (getuid()!=u || geteuid()!=u || getgid()!=g || getegid()!=g) return 11;
    if (getauxval(AT_UID)!=u || getauxval(AT_EUID)!=u ||
        getauxval(AT_GID)!=g || getauxval(AT_EGID)!=g || getauxval(AT_SECURE)!=0) return 12;
    if (syscall(SYS_setuid,u) || syscall(SYS_setgid,g)) return 13;
    DENY(syscall(SYS_setuid,0),EPERM,14);
    DENY(syscall(SYS_setgid,0),EPERM,15);
    DENY(syscall(SYS_setuid,g),EPERM,16);
    DENY(syscall(SYS_setgid,u),EPERM,17);
    DENY(syscall(SYS_setuid,0x100000000UL+u),EPERM,18);
    DENY(syscall(SYS_setgid,0x100000000UL+g),EPERM,19);
    if (getuid()!=u || geteuid()!=u || getgid()!=g || getegid()!=g) return 20;
    return 0;
}

static int family(void) {
    if (umask(0077)!=0022) return 21;
    int pid=syscall(SYS_fork);
    if (pid<0) return 22;
    if (!pid) {
        if (credentials(2001,3002) || umask(0027)!=0077) _exit(23);
        char *args[]={"self","after",0};
        if (execve("bad",args,0)!=-1 || errno!=ENOEXEC || credentials(2001,3002)) _exit(24);
        execve("self",args,0);
        _exit(25);
    }
    int status;
    if (waitpid(pid,&status,0)!=pid || status) return 26;
    if (credentials(2001,3002) || umask(0022)!=0077) return 27;
    return 0;
}

static int volume(void) {
    struct stat st;
    char b='?';
    unsigned u=getuid();
    if (u<2001 || u>2003) return 30;
    int code=credentials(u,u==2003 ? 3003 : 3002);
    if (code) return code;
    DENY(openat(AT_FDCWD,"foreign",O_CREAT|O_WRONLY,0666),EACCES,31);
    if (u==2001) {
        if (umask(0027)!=0022) return 32;
        int f=openat(AT_FDCWD,"box/mine",O_EXCL|O_CREAT|O_RDWR,0666);
        if (f<3) return 33;
        if (fstat(f,&st) || st.st_uid!=2001 || st.st_gid!=3002 || (st.st_mode&0777)!=0640) return 34;
        if (write(f,"A",1)!=1 || close(f)) return 35;
        return write(1,"owner",5)==5 ? 0 : 36;
    }
    DENY(openat(AT_FDCWD,"box/mine",O_WRONLY|O_TRUNC),EACCES,37);
    DENY(unlinkat(AT_FDCWD,"box/mine",0),EACCES,38);
    if (u==2002) {
        int f=openat(AT_FDCWD,"box/mine",O_RDONLY);
        if (f<3 || read(f,&b,1)!=1 || b!='A' || close(f)) return 39;
        return write(1,"group",5)==5 ? 0 : 40;
    }
    DENY(openat(AT_FDCWD,"box/mine",O_RDONLY),EACCES,41);
    return write(1,"other",5)==5 ? 0 : 42;
}

int main(int argc,char **argv) {
    if (argc==1) return credentials(1,65534);
    if (argc!=2) return 1;
    if (argv[1][0]=='4') return credentials(65534,1);
    if (argv[1][0]=='.') return volume();
    int code=credentials(2001,3002);
    if (code) return code;
    if (argv[1][0]=='f') return family();
    if (argv[1][0]=='a') return umask(0022)==0027 ? 0 : 43;
    if (argv[1][0]=='i') {
        int f=openat(AT_FDCWD,"tmp",O_DIRECTORY);
        struct stat s;
        if (f<3 || fstat(f,&s) || s.st_uid!=2001 || s.st_gid!=3002 ||
            (s.st_mode&0777)!=0700 || close(f)) return 44;
        f=openat(AT_FDCWD,"tmp/x",O_CREAT|O_RDWR,0600);
        if (f<3 || fstat(f,&s) || s.st_uid!=2001 || s.st_gid!=3002 || close(f) ||
            unlinkat(AT_FDCWD,"tmp/x",0)) return 45;
        return 0;
    }
    return 2;
}
