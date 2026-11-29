#include "common.h"
#include "protocol.h"

static void print_usage(const char *prog) {
    fprintf(stderr, "Usage: %s <server-host> <server-port> <verb> ...\n", prog);
    fprintf(stderr, "Verbs:\n");
    fprintf(stderr, "  submit \"<command>\" <timeout> [priority]\n");
    fprintf(stderr, "  status <id>\n");
    fprintf(stderr, "  cancel <id>\n");
    fprintf(stderr, "  fetch <id>\n");
}

int main(int argc, char *argv[]) {
    if (argc < 4) {
        print_usage(argv[0]);
        return 1;
    }

    const char *host = argv[1];
    int port = atoi(argv[2]);
    const char *verb = argv[3];

    int sockfd = connect_to_host(host, port);
    if (sockfd < 0) {
        fprintf(stderr, "client: cannot connect to %s:%d\n", host, port);
        return 3;
    }

    char line[512];

    if (strcmp(verb, "submit") == 0) {
        if (argc < 6) {
            fprintf(stderr, "Usage: %s <host> <port> submit \"<command>\" <timeout> [priority]\n", argv[0]);
            close(sockfd);
            return 1;
        }
        const char *cmd = argv[4];
        int timeout = atoi(argv[5]);
        int priority = (argc >= 7) ? atoi(argv[6]) : 0;
        if (priority < 0) priority = 0;
        if (priority > 9) priority = 9;

        size_t cmd_len = strlen(cmd);
        snprintf(line, sizeof(line), "SUBMIT %d %d %zu\n", timeout, priority, cmd_len);
        if (send_all(sockfd, line, strlen(line)) < 0 ||
            send_all(sockfd, cmd, cmd_len) < 0) {
            close(sockfd);
            return 1;
        }

        if (read_line(sockfd, line, sizeof(line)) <= 0) {
            close(sockfd);
            return 1;
        }

        if (strncmp(line, "JOB_ID ", 7) == 0) {
            printf("%s\n", line + 7);
            fflush(stdout);
            close(sockfd);
            return 0;
        } else {
            fprintf(stderr, "Unexpected reply: %s\n", line);
            close(sockfd);
            return 1;
        }

    } else if (strcmp(verb, "status") == 0) {
        if (argc < 5) {
            fprintf(stderr, "Usage: %s <host> <port> status <id>\n", argv[0]);
            close(sockfd);
            return 1;
        }
        const char *job_id = argv[4];
        snprintf(line, sizeof(line), "STATUS %s\n", job_id);
        if (send_all(sockfd, line, strlen(line)) < 0) {
            close(sockfd);
            return 1;
        }

        if (read_line(sockfd, line, sizeof(line)) <= 0) {
            close(sockfd);
            return 1;
        }

        if (strncmp(line, "UNKNOWN ", 8) == 0 || strcmp(line, "UNKNOWN") == 0) {
            printf("%s UNKNOWN\n", job_id);
            fflush(stdout);
            close(sockfd);
            return 2;
        } else if (strncmp(line, "STATUS_REPLY ", 13) == 0) {
            printf("%s\n", line + 13);
            fflush(stdout);
            close(sockfd);
            return 0;
        } else {
            fprintf(stderr, "Unexpected reply: %s\n", line);
            close(sockfd);
            return 1;
        }

    } else if (strcmp(verb, "cancel") == 0) {
        if (argc < 5) {
            fprintf(stderr, "Usage: %s <host> <port> cancel <id>\n", argv[0]);
            close(sockfd);
            return 1;
        }
        const char *job_id = argv[4];
        snprintf(line, sizeof(line), "CANCEL %s\n", job_id);
        if (send_all(sockfd, line, strlen(line)) < 0) {
            close(sockfd);
            return 1;
        }

        if (read_line(sockfd, line, sizeof(line)) <= 0) {
            close(sockfd);
            return 1;
        }

        if (strncmp(line, "UNKNOWN ", 8) == 0 || strcmp(line, "UNKNOWN") == 0) {
            printf("%s UNKNOWN\n", job_id);
            fflush(stdout);
            close(sockfd);
            return 2;
        } else if (strncmp(line, "CANCEL_REPLY ", 13) == 0) {
            const char *res = line + 13;
            printf("%s\n", res);
            fflush(stdout);
            close(sockfd);
            if (strstr(res, "ALREADY FINISHED")) {
                return 1;
            }
            return 0;
        } else {
            fprintf(stderr, "Unexpected reply: %s\n", line);
            close(sockfd);
            return 1;
        }

    } else if (strcmp(verb, "fetch") == 0) {
        if (argc < 5) {
            fprintf(stderr, "Usage: %s <host> <port> fetch <id>\n", argv[0]);
            close(sockfd);
            return 1;
        }
        const char *job_id = argv[4];
        snprintf(line, sizeof(line), "FETCH %s\n", job_id);
        if (send_all(sockfd, line, strlen(line)) < 0) {
            close(sockfd);
            return 1;
        }

        if (read_line(sockfd, line, sizeof(line)) <= 0) {
            close(sockfd);
            return 1;
        }

        if (strncmp(line, "UNKNOWN ", 8) == 0 || strcmp(line, "UNKNOWN") == 0) {
            printf("%s UNKNOWN\n", job_id);
            fflush(stdout);
            close(sockfd);
            return 2;
        } else if (strncmp(line, "FETCH_NOT_FINISHED", 18) == 0) {
            fprintf(stderr, "%s NOT FINISHED\n", job_id);
            close(sockfd);
            return 1;
        } else if (strncmp(line, "FETCH_OK ", 9) == 0) {
            size_t len = (size_t)strtoull(line + 9, NULL, 10);
            size_t remaining = len;
            char chunk[4096];
            while (remaining > 0) {
                size_t to_read = (remaining < sizeof(chunk)) ? remaining : sizeof(chunk);
                ssize_t n = recv(sockfd, chunk, to_read, 0);
                if (n <= 0) {
                    if (n < 0 && errno == EINTR) continue;
                    break;
                }
                fwrite(chunk, 1, (size_t)n, stdout);
                remaining -= (size_t)n;
            }
            fflush(stdout);
            close(sockfd);
            return 0;
        } else {
            fprintf(stderr, "Unexpected reply: %s\n", line);
            close(sockfd);
            return 1;
        }
    } else {
        print_usage(argv[0]);
        close(sockfd);
        return 1;
    }

    close(sockfd);
    return 0;
}
