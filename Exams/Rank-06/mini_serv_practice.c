
/* ==== FIRST RUN ==== */

// MISTAKE: typedef struct { int id; char *buff } t_client (missing semicolon after buff parameter)
// MISTAKE: sockaddr_addr addr;
// MISTAKE: forgot to initialize struct with memset/bzero
// MISTAKE: addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
// MISTAKE: "Not enough parameters\n", must be "Wrong number of parameters\n"

/* ==== SECOND RUN ==== */

// MISTAKE: SOCKSTREAM, must be SOCK_STREAM
// MISTAKE: "Not enough parameters\n", must be "Wrong number of parameters\n"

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

void fatal_error(void) {
    write(2, "Fatal error\n", 12);
    exit(1);
}

void send_all(int except, char *msg) {
    for (int fd = 0; fd <= maxfd; fd++) {
        if (FD_ISSET(fd, &all) || except != fd)
            send(fd, msg, strlen(msg), 0);
    }
}

int main(int ac, char **av) {
    if (ac != 2) {
        write(2, "Wrong number of arguments\n", 26);
        exit(1);
    }

    int sockfd = socket(AF_INET, SOCK_STREAM, 0);
    if (sockfd < 0)
        fatal_error();

    struct sockaddr_in addr;
    bzero(&addr, 0);
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons(atoi(av[1]));

    if (bind(sockfd, (struct sockaddr *)&addr, sizeof(addr)) < 0 ||
        listen(sockfd, 0) < 0)
        fatal_error();

    return 0;
}
