#define _GNU_SOURCE
#include <sys/socket.h>
#include <netinet/in.h>
#include <unistd.h>
#include <time.h>
#include <poll.h>
#include <errno.h>

long mq_stream_listen(int port) {
    int fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if (fd < 0) return -errno;
    struct sockaddr_in addr = {.sin_family=AF_INET, .sin_port=htons(port), .sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    if (bind(fd,(struct sockaddr *)&addr,sizeof addr) || listen(fd,128)) {
        int e=errno; close(fd); return -e;
    }
    return fd;
}
long mq_stream_accept(int fd) {
    int peer=accept4(fd,NULL,NULL,SOCK_NONBLOCK | SOCK_CLOEXEC);
    return peer < 0 ? -errno : peer;
}
long mq_stream_recv(int fd, void *buf, size_t size) {
    ssize_t n=recv(fd,buf,size,MSG_DONTWAIT);
    return n<0 ? -errno : n;
}
long mq_stream_now(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC,&t)) return -1;
    return t.tv_sec*1000 + t.tv_nsec/1000000;
}
long mq_stream_poll(long *fds, long *events, size_t n, int ms) {
    if (n>129) return -EINVAL;
    struct pollfd p[129];
    for(size_t i=0;i<n;i++) p[i]=(struct pollfd){fds[i],events[i],0};
    int k=poll(p,n,ms);
    if(k<0) return -errno;
    for(size_t i=0;i<n;i++) events[i]=p[i].revents;
    return k;
}

ssize_t rc7_driver_send(int fd, const void *bytes, size_t len) {
    ssize_t n = send(fd, bytes, len, MSG_DONTWAIT | MSG_NOSIGNAL);
    return n < 0 ? -errno : n;
}
