/* Compare loopback behaviour without contacting any outside service.
 * Each case gets a new listener, including after a failed check. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

enum test { BASIC, QUEUE, ACCEPT_FLAGS, BAD_FLAGS, HALF_CLOSE, BAD_HOW, COUNT };

static int check(enum test which) {
    struct sockaddr_in addr = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t len = sizeof addr;
    int server = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
    int clients[2] = {-1, -1}, peers[2] = {-1, -1};
    int result = 0, count = which == QUEUE ? 2 : 1;
    char value;
    if (server < 0) return errno;
    if (bind(server, (void *)&addr, len) || getsockname(server, (void *)&addr, &len)
        || listen(server, 2)) { result = errno; goto out; }
    if (len != sizeof addr || !addr.sin_port) { result = 201; goto out; }
    for (int i = 0; i < count; i++) {
        clients[i] = socket(AF_INET, SOCK_STREAM, 0);
        if (clients[i] < 0 || connect(clients[i], (void *)&addr, len)) {
            result = errno;
            goto out;
        }
        if (write(clients[i], "AB" + i, 1) != 1) { result = 202; goto out; }
    }
    if (which == BAD_FLAGS) {
        int bad = accept4(server, NULL, NULL, 1);
        if (bad >= 0) { close(bad); result = 203; goto out; }
        if (errno != EINVAL) { result = errno; goto out; }
    }
    for (int i = 0; i < count; i++) {
        int flags = SOCK_NONBLOCK | SOCK_CLOEXEC;
        int fd = which == ACCEPT_FLAGS ? accept4(server, NULL, NULL, flags)
                                       : accept(server, NULL, NULL);
        peers[i] = fd;
        if (fd < 0) { result = errno; goto out; }
        if (which == ACCEPT_FLAGS) {
            int fl = fcntl(fd, F_GETFL);
            if (fl < 0 || !(fl & O_NONBLOCK) || fcntl(fd, F_GETFD) != FD_CLOEXEC) {
                result = 204;
                goto out;
            }
        }
        if (read(fd, &value, 1) != 1 || value != "AB"[i]) { result = 205; goto out; }
    }
    if (which == BAD_HOW) {
        if (shutdown(peers[0], 3) != -1) { result = 206; goto out; }
        if (errno != EINVAL) { result = errno; goto out; }
    }
    for (int i = count - 1; i >= 0; i--) {
        if (write(peers[i], "CD" + i, 1) != 1 || read(clients[i], &value, 1) != 1
            || value != "CD"[i]) { result = 207; goto out; }
    }
    if (which == HALF_CLOSE) {
        if (shutdown(peers[0], SHUT_WR)) { result = errno; goto out; }
        if (read(clients[0], &value, 1) != 0 || write(clients[0], "Z", 1) != 1
            || read(peers[0], &value, 1) != 1 || value != 'Z') result = 208;
    }
out:
    for (int i = 0; i < count; i++) {
        if (peers[i] >= 0 && close(peers[i])) result = 209;
        if (clients[i] >= 0 && close(clients[i])) result = 210;
    }
    if (close(server)) result = 211;
    return result;
}

int main(void) {
    int failures = 0;
    for (int i = 0; i < COUNT; i++) {
        int n = check(i);
        char status[4] = {'0'+n/100, '0'+n/10%10, '0'+n%10, '\n'};
        if (write(1, status, sizeof status) != sizeof status) return 100;
        if (n) failures |= 1 << i;
    }
    return failures;
}
