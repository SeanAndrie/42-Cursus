#include <stdio.h>
#include <unistd.h>
#include <string.h>
#include <stdlib.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/select.h>

typedef struct { int id; char *buff; } t_client;

fd_set all;
int maxfd, next;
t_client clients[FD_SETSIZE];

void fatal(void) {
    write(2, "Fatal error\n", 12);
    exit(1);
}

void send_all(int except, char *msg) {
    for (int fd = 0; fd <= maxfd; fd++) {
        if (FD_ISSET(fd, &all) && fd != except)
            send(fd, msg, strlen(msg), MSG_NOSIGNAL);
    }
}

void add_client(int sock) {
    int fd = accept(sock, 0, 0);
    if (fd < 0 || fd >= FD_SETSIZE) {
        if (fd >= 0) close(fd);
        return ;
    }
    clients[fd] = (t_client) { next++, calloc(1, 1) };
    if (!clients[fd].buff) fatal();
    if (fd > maxfd) maxfd = fd;
    FD_SET(fd, &all);
    char msg[64];
    sprintf(msg, "server: client %d just arrived\n", clients[fd].id);
    send_all(fd, msg);
}

void remove_client(int fd) {
    char msg[64];
    sprintf(msg, "server: client %d just left\n", clients[fd].id);
    send_all(fd, msg);
    FD_CLR(fd, &all);
    close(fd);
    free(clients[fd].buff);
    clients[fd].buff = 0;
}

void flush_lines(int fd) {
    for (char *p; (p = strstr(clients[fd].buff, "\n")); ) {
        *p = 0;
        char *out = malloc(strlen(clients[fd].buff) + 64);
        if (!out) fatal();
        sprintf(out, "client %d: %s\n", clients[fd].id, clients[fd].buff);
        send_all(fd, out);
        free(out);
        memmove(clients[fd].buff, p + 1, strlen(p + 1) + 1);
    }
}

int main(int ac, char **av) {
    if (ac != 2) {
        write(2, "Wrong number of arguments\n", 26);
        exit(1);
    }

    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) fatal();
    struct sockaddr_in addr;
    bzero(&addr, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons(atoi(av[1]));

    if (bind(sock, (struct sockaddr *)&addr, sizeof(addr)) < 0 ||
        listen(sock, SOMAXCONN) < 0)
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
            if (!FD_ISSET(fd, &rd)) continue;
            if (fd == sock) {
                add_client(fd);
                continue;
            }
            int n = recv(fd, tmp, sizeof(tmp) - 1, 0);
            if (n <= 0) {
                remove_client(fd);
                continue;
            }
            tmp[n] = 0;
            char *nb = realloc(clients[fd].buff, strlen(clients[fd].buff) + n + 1);
            if (!nb) fatal();
            clients[fd].buff = nb;
            strcat(clients[fd].buff, tmp);
            flush_lines(fd);
        }
    }
    return 0;
}
