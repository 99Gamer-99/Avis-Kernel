#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>

int main(void) {
    const size_t n = 16u << 20;
    unsigned char *p = mmap(NULL,n,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
    if (p == MAP_FAILED) return 1;
    for (size_t i=0; i<n; ++i) {
        if (p[i]) return 2;
        p[i] = (unsigned char)(i+17);
    }
    if (mprotect(p,n,PROT_READ)) return 3;
    for (size_t i=0; i<n; ++i)
        if (p[i] != (unsigned char)(i+17)) return 4;
    if (munmap(p,n)) return 5;
    for (unsigned i=0; i<1000; ++i) {
        p = mmap(NULL,4096,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
        if (p == MAP_FAILED || p[0] || p[4095]) return 6;
        p[0] = p[4095] = 33;
        if (munmap(p,4096)) return 7;
    }
    volatile unsigned char *large = malloc(1u<<20);
    if (!large) return 8;
    for (size_t i=0; i<(1u<<20); i+=4096) large[i] = 42;
    if (large[(1u<<20)-4096] != 42) return 9;
    free((void *)large);
    return write(1,"OK\n",3) != 3;
}
