SAMPLE := sample
PRACT := practice

CC := cc
CFLAGS := -Wall -Werror -Wextra

SRCS := mini_serv_sample.c, mini_serv_practice.c

all: $(SAMPLE) $(PRACT)

$(SAMPLE): mini_serv_sample.o
	$(CC) $(CFLAGS) $< -o $@

$(PRACT): mini_serv_practice.o
	$(CC) $(CFLAGS) $< -o $@

clean:
	@rm -f mini_serv_sample.o
	@rm -f mini_serv_practice.o

fclean: clean
	@rm -f $(SAMPLE)
	@rm -f $(PRACT)

re: fclean $(SAMPLE) $(PRACT)

.PHONY: re fclean clean all
