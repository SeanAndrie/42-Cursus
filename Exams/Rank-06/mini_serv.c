#include <unistd.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <netinet/in.h>
#include <sys/select.h>
#include <sys/socket.h>

typedef struct { int id; char *b; } t_client;

t_client c[FD_SETSIZE];
fd_set all;
int maxfd, next;

void fatal(void) {
    write(2, "Fatal error\n", 12);
    exit(1);
}

void send_all(int ex, char *s) {
    for (int fd = 0; fd <= maxfd; fd++)
        if (FD_ISSET(fd, &all) && fd != ex)
            send(fd, s, strlen(s), 0);
}

// Accept incoming connections
void add_client(int sock) {
    int fd = accept(sock, 0, 0);
    if (fd < 0 || fd >= FD_SETSIZE) {
        if (fd >= 0)
            close(fd);
        return;
    }
    c[fd].id = next++;
    c[fd].b = calloc(1, 1);
    if (!c[fd].b)
        fatal();
    if (fd > maxfd)
        maxfd = fd;
    FD_SET(fd, &all);
    char msg[64];
    sprintf(msg, "server: client %d just arrived\n", c[fd].id);
    send_all(fd, msg);
}

// Remove client; Broadcast that client fd just left; Remove from all; Free and reset client buffer
void rm_client(int fd) {
    char msg[64];
    sprintf(msg, "server: client %d just left\n", c[fd].id);
    send_all(fd, msg);
    FD_CLR(fd, &all);
    close(fd);
    free(c[fd].b);
    c[fd].b = 0;
}

void flush_lines(int fd) {
    char *p;
    while ((p = strstr(c[fd].b, "\n"))) {
        *p = 0;
        char out[strlen(c[fd].b) + 64];
        sprintf(out, "client %d: %s\n", c[fd].id, c[fd].b);
        send_all(fd, out);
        char *d = c[fd].b;
        char *s = p + 1;
        while ((*d++ = *s++))
            ;
    }
}

int main(int ac, char **av) {
    if (ac != 2) {
        write(2, "Wrong number of arguments\n", 26);
        exit(1);
    }

    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0)
        fatal();

    struct sockaddr_in a;
    memset(&a, 0, sizeof(a));
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = htons(atoi(av[1]));

    if (bind(sock, (struct sockaddr *)&a, sizeof(a)) < 0 || listen(sock, 128) < 0)
        fatal();

    FD_ZERO(&all);
    maxfd = sock;
    char tmp[4096];

    while (1) {
        fd_set rd = all;
        FD_SET(sock, &rd);
        if (select(maxfd + 1, &rd, 0, 0, 0) < 0)
            continue;

        for (int fd = 0; fd <= maxfd; fd++) {
            if (!FD_ISSET(fd, &rd))
                continue;
            if (fd == sock) {
                add_client(sock);
                continue;
            }

            int n = recv(fd, tmp, sizeof(tmp) - 1, 0);
            if (n <= 0) {
                rm_client(fd);
                continue;
            }

            tmp[n] = 0;
            char *nb = realloc(c[fd].b, strlen(c[fd].b) + n + 1);
            if (!nb)
                fatal();
            c[fd].b = nb;
            strcat(c[fd].b, tmp);
            flush_lines(fd);
        }
    }
    return 0;
}
