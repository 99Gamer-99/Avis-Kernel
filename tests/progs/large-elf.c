/* A real PT_LOAD, including an aligned 15 MiB read-only object. */
#include <stdio.h>
#define SIZE (15*1024*1024)
static const unsigned char payload[SIZE] = {
    [0]=1,[4096*1024]=2,[4096*2048]=3,[4096*3072]=4,[SIZE-1]=5
};
int main(void) {
    const volatile unsigned char *p=payload;
    unsigned sum=0;
    for (int i=0; i<SIZE; i+=4096) sum+=p[i];
    if (sum!=10 || p[SIZE-1]!=5) return 94;
    puts("Merhaba");
    return 0;
}
