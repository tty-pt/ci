#define _POSIX_C_SOURCE 200809L

#include "axil_embed.h"

#include <arpa/inet.h>
#include <assert.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <ttypt/axil.h>
#include <ttypt/xy.h>
#include <unistd.h>

static int
health_handler(socket_t cfd, char *body)
{
	(void)body;
	axil_respond_plain(cfd, 200, "embed-ok");
	return 0;
}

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

static void
write_file(const char *path, const char *content)
{
	FILE *f = fopen(path, "wb");
	assert(f != NULL);
	assert(fwrite(content, 1, strlen(content), f) == strlen(content));
	assert(fclose(f) == 0);
}

static void
assert_file_content(const char *path, const char *expected)
{
	FILE *f = fopen(path, "rb");
	assert(f != NULL);
	char buf[128] = {0};
	size_t n = fread(buf, 1, sizeof(buf) - 1, f);
	fclose(f);
	buf[n] = '\0';
	assert(strcmp(buf, expected) == 0);
}

int
main(void)
{
	/* Simulate iOS/Android split: writable data_dir vs separate read-only asset_dir */
	char data_tmpl[]  = "/tmp/axil_embed_data_XXXXXX";
	char asset_tmpl[] = "/tmp/axil_embed_assets_XXXXXX";
	char *data_dir  = mkdtemp(data_tmpl);
	char *asset_dir = mkdtemp(asset_tmpl);
	assert(data_dir != NULL);
	assert(asset_dir != NULL);

	char asset[512], seed_dir[512], seed_file[512];
	char var_dir[512], seeded_dst[512], htdocs_link[512], allow[512];
	snprintf(asset, sizeof(asset), "%s/hello.txt", asset_dir);
	snprintf(seed_dir, sizeof(seed_dir), "%s/seed", asset_dir);
	snprintf(seed_file, sizeof(seed_file), "%s/seed/init.txt", asset_dir);
	snprintf(var_dir, sizeof(var_dir), "%s/var", data_dir);
	snprintf(seeded_dst, sizeof(seeded_dst), "%s/var/init.txt", data_dir);
	snprintf(htdocs_link, sizeof(htdocs_link), "%s/htdocs", data_dir);
	snprintf(allow, sizeof(allow), "%s/serve.allow", data_dir);

	assert(mkdir(seed_dir, 0755) == 0);
	write_file(asset, "static-asset-ok");
	write_file(seed_file, "seeded-v1");

	axil_register_handler("/health", health_handler);

	/* Cycle 1: ephemeral loopback port, dynamic route + separate asset_dir + first-run seed */
	int port1 = app_start(data_dir, asset_dir, 0);
	assert(port1 > 0);
	assert(app_port() == port1);

	struct stat st;
	assert(stat(var_dir, &st) == 0 && S_ISDIR(st.st_mode));
	assert(lstat(htdocs_link, &st) == 0 && S_ISLNK(st.st_mode));
	assert_file_content(seeded_dst, "seeded-v1");

	/* Mutate seeded file to verify restart never clobbers user data */
	write_file(seeded_dst, "user-edited");

	char resp[4096];
	int n = http_get(port1, "/health", resp, sizeof(resp));
	assert(n > 0);
	assert(strstr(resp, "200 OK") != NULL);
	assert(strstr(resp, "embed-ok") != NULL);

	n = http_get(port1, "/hello.txt", resp, sizeof(resp));
	assert(n > 0);
	assert(strstr(resp, "200 OK") != NULL);
	assert(strstr(resp, "static-asset-ok") != NULL);

	app_stop();
	assert(app_port() == 0);
	assert(http_get(port1, "/health", resp, sizeof(resp)) < 0);

	/* Cycle 2: clean restart in same process, preserving user data */
	int port2 = app_start(data_dir, asset_dir, 0);
	assert(port2 > 0);
	assert(app_port() == port2);
	assert_file_content(seeded_dst, "user-edited");

	n = http_get(port2, "/health", resp, sizeof(resp));
	assert(n > 0);
	assert(strstr(resp, "200 OK") != NULL);
	assert(strstr(resp, "embed-ok") != NULL);

	app_stop();
	assert(app_port() == 0);

	/* Cleanup */
	unlink(seed_file);
	rmdir(seed_dir);
	unlink(asset);
	rmdir(asset_dir);
	unlink(seeded_dst);
	unlink(htdocs_link);
	unlink(allow);
	rmdir(var_dir);
	rmdir(data_dir);

	printf("test_embed: PASS (port1=%d, port2=%d)\n", port1, port2);
	return 0;
}
