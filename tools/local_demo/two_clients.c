// Two independent binary HTTP exchanges on one Linux server thread.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <unistd.h>

static pid_t child;
static int markers;
static void stop(int sig) {
    if (child > 0) {
        kill(-child, SIGKILL);
        kill(child, SIGKILL);
        waitpid(child, NULL, 0);
    }
    _exit(128 + sig);
}
static void require(int ok, const char *phase) {
    if (!ok) {
        fprintf(stderr, "FAIL: %s\n", phase);
        stop(0);
    }
}
static int marker(const char *name) {
    char line[65];
    size_t n = 0;
    alarm(5);
    for (;;) {
        require(n < 64 && read(markers, line+n, 1) == 1, name);
        if (line[n] == '\n') break;
        ++n;
    }
    line[n] = 0;
    size_t start = strlen(name);
    require(n > start && !memcmp(line, name, start) &&
            strspn(line+start, "0123456789") == n-start, name);
    long value = strtol(line+start, NULL, 10);
    require(value > 0 && value <= 2147483647, name);
    return (int)value;
}
static int connect_local(int port) {
    alarm(5);
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in addr = {.sin_family=AF_INET, .sin_port=htons(port),
        .sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    require(fd >= 0 && connect(fd, (struct sockaddr *)&addr, sizeof addr)==0, "connect");
    return fd;
}
static void send_all(int fd, const char *data, size_t len) {
    alarm(5);
    while (len) {
        ssize_t n = send(fd, data, len, MSG_NOSIGNAL);
        require(n>0, "send");
        data += n;
        len -= n;
    }
}
static void response(int fd, const char *body, size_t size) {
    char expected[128], received[129];
    int h = snprintf(expected, sizeof expected,
        "HTTP/1.1 200 \r\nContent-Length: %zu\r\nConnection: close\r\n\r\n", size);
    require(h>0 && h+size <= sizeof expected, "header");
    memcpy(expected+h, body, size);
    size_t used = 0;
    alarm(5); // One absolute phase budget, including EOF.
    for (;;) {
        ssize_t n = read(fd, received+used, h+size+1-used);
        if (!n) break;
        require(n>0, "read");
        used += n;
        require(used <= h+size && !memcmp(received, expected, used), "response bytes");
    }
    require(used == h+size, "early EOF");
    require(marker("RESPONSE ")==child, "response main TID");
    close(fd);
}
int main(int argc, char **argv) {
    int p[2];
    require(argc==2 && pipe(p)==0, "usage: two_clients SERVER");
    pid_t parent = getpid();
    child = fork();
    require(child>=0, "fork");
    if (!child) {
        if (setsid()<0 || prctl(PR_SET_PDEATHSIG,SIGKILL) || getppid()!=parent ||
            dup2(p[1],1)<0 || !freopen("/dev/null","r",stdin)) _exit(126);
        close(p[0]); close(p[1]);
        execl(argv[1],argv[1],(char *)NULL);
        _exit(127);
    }
    signal(SIGALRM,stop); signal(SIGINT,stop); signal(SIGTERM,stop);
    close(p[1]); markers=p[0];
    int port=marker("PORT ");
    require(port<=65535, "port range");
    const char body[]="\0A\xff\r\n\r\n\x80Z";
    const char first[]="POST /items/a HTTP/1.1\r\nHost: local\r\nContent-Length: 9\r\n\r\n\0A\xff";
    int a=connect_local(port);
    send_all(a,first,sizeof first-1);
    require(marker("PARK ")==child,"park main TID");
    int b=connect_local(port);
    const char get[]="GET /sample HTTP/1.1\r\nHost: local\r\n\r\n";
    send_all(b,get,sizeof get-1);
    response(b,"\0\xff",2);
    send_all(a,body+3,sizeof body-4);
    response(a,body,sizeof body-1);
    int status;
    alarm(5);
    require(waitpid(child,&status,0)==child,"wait");
    child=0;
    require(WIFEXITED(status) && !WEXITSTATUS(status),"server exit");
    char extra;
    alarm(5);
    require(read(markers,&extra,1)==0,"extra markers");
    alarm(0);
    puts("PASS: B completed before A resumed; exact responses and EOF, all markers on main TID");
}
