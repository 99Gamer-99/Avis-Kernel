/* Linux and Avis run this same GCC/glibc executable, including libc startup. */
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    puts("Merhaba");
    return argc > 1 && strcmp(argv[1], "42") == 0 ? 42 : 0;
}
