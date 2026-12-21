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

#include <arpa/inet.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

// The guest NIC may time out while the peer is preparing a response.
// Retry reads on that same socket, never resend the GET. The budget
// applies to the whole transfer, not to each byte or packet.
static ssize_t receive(int fd, char *data, size_t n, unsigned *retries) {
    for (;;) {
        ssize_t got = read(fd, data, n);
        if (got >= 0 || errno != ETIMEDOUT || !*retries) return got;
        --*retries;
    }
}

static int starts(const char *s, const char *lower) {
    while (*lower) {
        unsigned char c = *s++;
        if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
        if (c != *lower++) return 0;
    }
    return 1;
}

static char *line_end(char *s) {
    while (*s && *s != '\r' && *s != '\n') ++s;
    return *s == '\r' && s[1] == '\n' ? s : NULL;
}

// Test server contract: a 200 response with a single decimal length.
// No chunked coding, redirects, or close-delimited bodies in this probe.
static int response_size(char *header, size_t used, size_t *out) {
    for (size_t i=0; i<used; ++i) if (!header[i]) return 0;
    header[used] = 0;
    if (!starts(header,"http/1.0 200 ") && !starts(header,"http/1.1 200 ")) return 0;
    char *line = line_end(header);
    if (!line) return 0;
    line += 2;
    int seen = 0;
    while (*line) {
        char *end = line_end(line);
        if (!end) return 0;
        if (end == line) return seen && !end[2];
        *end = 0;
        if (starts(line,"transfer-encoding:")) return 0;
        if (starts(line,"content-length:")) {
            if (seen) return 0;
            char *p = line + 15;
            while (*p == ' ' || *p == '\t') ++p;
            if (*p < '0' || *p > '9') return 0;
            size_t size = 0;
            while (*p >= '0' && *p <= '9') {
                unsigned digit = *p++ - '0';
                if (size > (SIZE_MAX - digit) / 10) return 0;
                size = size * 10 + digit;
            }
            while (*p == ' ' || *p == '\t') ++p;
            if (*p) return 0;
            *out = size;
            seen = 1;
        }
        line = end + 2;
    }
    return 0;
}

int main(int argc,char **argv) {
    int port=argc>1 ? atoi(argv[1]) : 0;
    if (port<=0 || port>65535) { errno=EINVAL; return error(); }
    struct sockaddr_in dst={.sin_family=AF_INET,.sin_port=htons(port)};
    dst.sin_addr.s_addr=htonl(argc==3 && !strcmp(argv[2],"guest") ? 0x0a000202 : INADDR_LOOPBACK);
    int fd=socket(AF_INET,SOCK_STREAM,0);
    if (fd<0 || connect(fd,(void *)&dst,sizeof dst)) return error();
    const char req[]="GET / HTTP/1.0\r\nHost: localhost\r\n\r\n";
    if (write(fd,req,sizeof req-1)!=sizeof req-1) return error();
    char b[4097];
    unsigned end=0, retries=8;
    size_t used=0, left=0;
    while (used<sizeof b-1 && end!=0x0d0a0d0a) {
        ssize_t n=receive(fd,b+used,1,&retries);
        if (n<0) return error();
        if (!n) { errno=EIO; return error(); }
        end=(end<<8)|(unsigned char)b[used++];
    }
    if (!response_size(b,used,&left)) { errno=EIO; return error(); }
    for (;;) {
        ssize_t n=receive(fd,b,sizeof b-1,&retries);
        if (n<0) return error();
        if (!n) break;
        if ((size_t)n>left) { errno=EIO; return error(); }
        if (write(1,b,n)!=n) return error();
        left-=(size_t)n;
    }
    if (left) { errno=EIO; return error(); }
    return close(fd) ? error() : 0;
}
