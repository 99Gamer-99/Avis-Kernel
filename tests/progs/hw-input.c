#include <unistd.h>
int main(void) {
    char line[80];
    ssize_t n=read(0,line,sizeof line);
    if (n<=0 || line[n-1]!='\n') return 1;
    return write(1,line,n)!=n;
}

