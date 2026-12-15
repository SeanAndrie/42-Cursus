#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <sys/select.h>

/* --- Global server state -------------------------------------------------- */
/* ids[fd]   = client id assigned to the connection on this fd.               */
/* bufs[fd]  = pending received data for this client (NUL-terminated string). */
/* sock      = listening server socket fd.                                    */
/* maxfd     = highest fd currently tracked (needed by select).               */
/* next_id   = id to give to the next accepted client.                        */
/* all       = master set of active client fds.                               */
int ids[FD_SETSIZE];
char *bufs[FD_SETSIZE];
int sock, maxfd, next_id;
fd_set all;

/* --- Fatal error handler -------------------------------------------------- */
/* Subject requires: on unrecoverable setup/syscall/malloc errors, print      */
/* "Fatal error" to stderr and exit with status 1.                            */
void fatal(void)
{
	write(2, "Fatal error\n", 12);
	exit(1);
}

/* --- Broadcast helper ----------------------------------------------------- */
/* Send string `s` to every connected client in `all`, except `except`.       */
/* Used for join/leave notifications and relayed chat lines.                  */
void send_all(int except, char *s)
{
	for (int fd = 0; fd <= maxfd; fd++)
		if (FD_ISSET(fd, &all) && fd != except)
			send(fd, s, strlen(s), 0);
}

int main(int ac, char **av)
{
	/* --- Argument validation --------------------------------------------- */
	/* Program expects exactly one argument: the port to bind to.            */
	if (ac != 2)
	{
		write(2, "Wrong number of arguments\n", 26);
		exit(1);
	}

	/* --- Listening socket setup ------------------------------------------ */
	/* Create a TCP/IPv4 socket.                                            */
	sock = socket(AF_INET, SOCK_STREAM, 0);
	if (sock < 0)
		fatal();

	/* Prepare address: listen only on 127.0.0.1 (2130706433) on given port. */
	struct sockaddr_in addr;
	bzero(&addr, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_addr.s_addr = htonl(2130706433);
	addr.sin_port = htons(atoi(av[1]));

	/* Bind socket to the address/port, then start listening for clients.    */
	if (bind(sock, (struct sockaddr *)&addr, sizeof(addr)) < 0)
		fatal();
	if (listen(sock, 128) < 0)
		fatal();

	/* --- fd_set / loop state initialization ------------------------------ */
	/* `all` starts empty; add/update happens as clients connect/disconnect. */
	FD_ZERO(&all);
	maxfd = sock;
	char tmp[4096]; /* temporary buffer for recv() chunks */
	char msg[64];   /* formatted server notification messages */

	/* --- Main event loop -------------------------------------------------- */
	/* Repeatedly wait for readable fds with select(), then handle them.     */
	while (1)
	{
		/* Build the read set for this select() call: all clients + server. */
		fd_set rd = all;
		FD_SET(sock, &rd);
		if (select(maxfd + 1, &rd, 0, 0, 0) < 0)
			continue;

		/* Scan all possible fds and process the ones marked readable.       */
		for (int fd = 0; fd <= maxfd; fd++)
		{
			if (!FD_ISSET(fd, &rd))
				continue;

			/* --- New incoming connection on the listening socket -------- */
			if (fd == sock)
			{
				int c = accept(sock, 0, 0);
				/* Reject failed accepts or fds outside indexable range.   */
				if (c < 0 || c >= FD_SETSIZE)
				{
					if (c >= 0)
						close(c);
					continue;
				}
				/* Assign id, create empty per-client buffer, track fd.    */
				ids[c] = next_id++;
				bufs[c] = calloc(1, 1);
				if (!bufs[c])
					fatal();
				if (c > maxfd)
					maxfd = c;
				/* Notify others that a new client arrived, then add it.   */
				sprintf(msg, "server: client %d just arrived\n", ids[c]);
				send_all(c, msg);
				FD_SET(c, &all);
				continue;
			}

			/* --- Data from an existing client --------------------------- */
			int n = recv(fd, tmp, sizeof(tmp) - 1, 0);

			/* n <= 0 means disconnect or read error: clean up client.     */
			if (n <= 0)
			{
				FD_CLR(fd, &all);
				close(fd);
				free(bufs[fd]);
				bufs[fd] = 0;
				sprintf(msg, "server: client %d just left\n", ids[fd]);
				send_all(fd, msg);
				continue;
			}

			/* --- Append received chunk to this client's buffer ---------- */
			/* NUL-terminate chunk, grow buffer, and concatenate it.       */
			tmp[n] = 0;
			char *nb = realloc(bufs[fd], strlen(bufs[fd]) + n + 1);
			if (!nb)
				fatal();
			bufs[fd] = nb;
			strcat(bufs[fd], tmp);

			/* --- Extract complete lines and broadcast them -------------- */
			/* A single recv may contain multiple '\n'; handle each line.  */
			char *p;
			while ((p = strstr(bufs[fd], "\n")))
			{
				/* Split at newline: bufs[fd] becomes the current line.    */
				*p = 0;

				/* Build "client <id>: <line>\n" for all other clients.    */
				sprintf(msg, "client %d: ", ids[fd]);
				char *out = malloc(strlen(msg) + strlen(bufs[fd]) + 2);
				if (!out)
					fatal();
				strcpy(out, msg);
				strcat(out, bufs[fd]);
				strcat(out, "\n");
				send_all(fd, out);
				free(out);

				/* Remove the consumed line, keep any remaining buffered data. */
				memmove(bufs[fd], p + 1, strlen(p + 1) + 1);
			}
		}
	}
	return 0;
}
