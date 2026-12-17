#include <math.h>
#include <stdio.h>
#include <string.h>
int main(int argc, char **argv) {
    volatile double x=81.0;
    printf("sqrt=%d\n",(int)sqrt(x));
    return argc>1 && !strcmp(argv[1],"42") ? 42 : 0;
}

