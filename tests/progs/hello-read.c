#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

static int error(void) {
    int e = errno;
    char message[32];
    int n = snprintf(message, sizeof message, "hata=%d\n", e);
    if (n > 0 && n < (int)sizeof message) write(2, message, n);
    return 1;
}

int main(int argc, char **argv) {
    if (argc != 2) { errno = EINVAL; return error(); }
    int fd = openat(AT_FDCWD, argv[1], O_RDONLY);
    if (fd < 0) return error();
    char buf[4096];
    for (;;) {
        ssize_t n = read(fd, buf, sizeof buf);
        if (n < 0) return error();
        if (!n) break;
        for (ssize_t i = 0; i < n;) {
            ssize_t sent = write(1, buf+i, n-i);
            if (sent < 0) return error();
            if (!sent) { errno = EIO; return error(); }
            i += sent;
        }
    }
    return close(fd) ? error() : 0;
}
