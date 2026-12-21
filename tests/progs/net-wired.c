/* Ring 3 Linux ABI probe for a disposable login disk. The host withholds
 * all replies until it receives three distinct requests on three ports. */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/select.h>
#include <sys/syscall.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)

static int wait_for(int fd, short events) {
    struct pollfd fds[] = {{-1, POLLIN, 0}, {fd, events, 0}};
    return syscall(SYS_poll, fds, 2, 3000) == 1 && !fds[0].revents &&
           (fds[1].revents & events) != 0;
}

int main(int argc, char **argv) {
    char ch;
    int one = 1, value = 0, slots[3];
    socklen_t size = sizeof value;
    struct sockaddr_in addr = {.sin_family=AF_INET, .sin_addr.s_addr=htonl(0x0a000202)};
    if (argc == 1) {
        CHECK(socket(AF_INET, SOCK_STREAM, 0) == -1 && errno == EPERM);
        return 0;
    }
    CHECK(argc == 6);
    int fd = open("/dev/null", O_RDWR);
    CHECK(fd >= 3 && write(fd, "x", 1) == 1 && read(fd, &ch, 1) == 0 && !close(fd));
    CHECK(open("/etc/resolv.conf", O_WRONLY) == -1 && errno == EACCES);
    uint64_t tick = 5;
    fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    CHECK(fd >= 3 && read(fd, &tick, 8) == -1 && errno == EAGAIN);
    CHECK(write(fd, &tick, 8) == 8 && wait_for(fd, POLLIN));
    tick = 0;
    CHECK(read(fd, &tick, 8) == 8 && tick == 5 && !close(fd));
    struct pollfd missing = {31, POLLIN, 0};
    CHECK(syscall(SYS_poll, &missing, 1, 0) == 1 && missing.revents == POLLNVAL);
    CHECK(syscall(SYS_poll, 1, 1, 0) == -1 && errno == EFAULT);
    fd_set rd;
    FD_ZERO(&rd);
    FD_SET(31, &rd);
    struct timeval tv = {0};
    CHECK(syscall(SYS_select, 32, &rd, 0, 0, &tv) == -1 && errno == EBADF);
    for (int i = 0; i < 3; i++) {
        int type = i == 2 ? SOCK_DGRAM : SOCK_STREAM;
        slots[i] = fd = socket(AF_INET, type | SOCK_CLOEXEC, 0);
        CHECK(fd >= 3 && fcntl(fd, F_GETFD) == FD_CLOEXEC);
        CHECK(!fcntl(fd, F_SETFL, O_NONBLOCK) && (fcntl(fd, F_GETFL) & O_NONBLOCK));
        CHECK(!getsockopt(fd, SOL_SOCKET, SO_TYPE, &value, &size) && value == type);
        CHECK(setsockopt(fd, SOL_SOCKET, 12345, &one, size) == -1 && errno == ENOPROTOOPT);
        addr.sin_port = htons(atoi(argv[1+i]));
        if (type == SOCK_STREAM) {
            CHECK(!setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, size));
            CHECK(!getsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &value, &size) && value == 1);
            CHECK(connect(fd, (void *)&addr, sizeof addr) == -1 && errno == EINPROGRESS);
            CHECK(wait_for(fd, POLLOUT));
            CHECK(!getsockopt(fd, SOL_SOCKET, SO_ERROR, &value, &size) && !value);
            CHECK(recv(fd, &ch, 1, 0) == -1 && errno == EAGAIN);
            CHECK(send(fd, "AB"+i, 1, MSG_NOSIGNAL) == 1);
        } else {
            CHECK(sendto(fd, "C", 1, 0, (void *)&addr, sizeof addr) == 1);
        }
        struct sockaddr_in local;
        socklen_t n = sizeof local;
        CHECK(!getsockname(fd, (void *)&local, &n) && local.sin_port &&
              local.sin_addr.s_addr == htonl(0x0a00020f));
    }
    fd = socket(AF_INET, SOCK_DGRAM, 0);
    CHECK(fd >= 3 && connect(fd, (void *)&addr, sizeof addr) == -1 && errno == EBUSY);
    CHECK(!close(fd));
    for (int i = 0; i < 3; i++) {
        fd = slots[i];
        FD_ZERO(&rd);
        FD_SET(fd, &rd);
        tv = (struct timeval){3, 0};
        CHECK(syscall(SYS_select, fd+1, &rd, 0, 0, &tv) == 1 && FD_ISSET(fd, &rd));
        CHECK(recv(fd, &ch, 1, MSG_PEEK) == 1 && ch == "abc"[i]);
        CHECK(read(fd, &ch, 1) == 1 && ch == "abc"[i] && !close(fd));
    }
    for (int i = 0; i < 2; i++) {
        slots[i] = fd = socket(AF_INET, SOCK_DGRAM | SOCK_NONBLOCK, 0);
        addr.sin_port = htons(atoi(argv[3+i]));
        CHECK(fd >= 3 && !connect(fd, (void *)&addr, sizeof addr));
        CHECK(send(fd, "X", 1-i, 0) == 1-i);
    }
    struct iovec vec = {&ch, 1};
    struct msghdr message = {.msg_iov = &vec, .msg_iovlen = 1};
    CHECK(wait_for(slots[0], POLLIN) && recvmsg(slots[0], &message, 0) == 1);
    CHECK(ch == 'x' && message.msg_flags == MSG_TRUNC && !close(slots[0]));
    CHECK(wait_for(slots[1], POLLIN) && recv(slots[1], &ch, 1, 0) == 0);
    CHECK(recv(slots[1], &ch, 1, 0) == -1 && errno == EAGAIN && !close(slots[1]));
    addr.sin_port = htons(atoi(argv[5]));
    fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
    CHECK(fd >= 3 && connect(fd, (void *)&addr, sizeof addr) == -1 && errno == EINPROGRESS);
    CHECK(wait_for(fd, POLLERR));
    CHECK(!getsockopt(fd, SOL_SOCKET, SO_ERROR, &value, &size) && value == ECONNREFUSED);
    CHECK(!getsockopt(fd, SOL_SOCKET, SO_ERROR, &value, &size) && !value);
    CHECK(!close(fd));
    return 0;
}
