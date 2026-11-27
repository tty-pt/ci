#define _POSIX_C_SOURCE 200809L

#include "axil_embed.h"

#include <arpa/inet.h>
#include <assert.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int
http_get(int port, const char *path, char *out, size_t out_cap)
{
	int fd = socket(AF_INET, SOCK_STREAM, 0);
	if (fd < 0)
		return -1;

	struct sockaddr_in addr;
	memset(&addr, 0, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	addr.sin_port = htons((uint16_t)port);

	if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
		close(fd);
		return -1;
	}

	char req[256];
	int n = snprintf(req, sizeof(req),
			 "GET %s HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n",
			 path);
	if (n <= 0 || write(fd, req, (size_t)n) != n) {
		close(fd);
		return -1;
	}

	size_t total = 0;
	while (total + 1 < out_cap) {
		ssize_t r = read(fd, out + total, out_cap - 1 - total);
		if (r <= 0)
			break;
		total += (size_t)r;
	}
	out[total] = '\0';
	close(fd);
	return (int)total;
}

int
main(void)
{
	/* Isolated empty data_dir: zero .so files anywhere in CWD. */
	char data_tmpl[] = "/tmp/axil_static_embed_XXXXXX";
	char *data_dir = mkdtemp(data_tmpl);
	assert(data_dir != NULL);

	int port = app_start(data_dir, NULL, 0);
	assert(port > 0);

	char resp[4096];
	int n = http_get(port, "/static-ssr", resp, sizeof(resp));
	assert(n > 0);
	assert(strstr(resp, "200 OK") != NULL);
	assert(strstr(resp, "static-ssr-ok:47") != NULL);

	app_stop();
	assert(app_port() == 0);

	char cmd[1200];
	snprintf(cmd, sizeof(cmd), "rm -rf '%s'", data_dir);
	(void)system(cmd);

	printf("test_static_embed: PASS (port=%d, zero-dlopen XY_MEM_MODULE cross-mod hook -> 47)\n",
	       port);
	return 0;
}
