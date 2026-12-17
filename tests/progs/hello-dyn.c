#include <stdio.h>
#include <string.h>
int main(int argc, char **argv) {
    puts("Merhaba");
    return argc>1 && !strcmp(argv[1],"42") ? 42 : 0;
}

