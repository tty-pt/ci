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
#include <unistd.h>

static int
http_get_raw(int port, const char *path, unsigned char *out, size_t out_cap)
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
copy_file(const char *src, const char *dst)
{
	FILE *in = fopen(src, "rb");
	assert(in != NULL);
	FILE *out = fopen(dst, "wb");
	assert(out != NULL);
	char buf[4096];
	size_t n;
	while ((n = fread(buf, 1, sizeof(buf), in)) > 0)
		assert(fwrite(buf, 1, n, out) == n);
	fclose(out);
	fclose(in);
}

/*
 * Generic zero-dlopen embedded app smoke test.
 * Usage: test_app_static_embed <app_dir> <mods_load> [route ...]
 */
int
main(int argc, char **argv)
{
	const char *app_dir = (argc > 1 && argv[1][0]) ? argv[1] : getenv("APP_DIR");
	const char *mods_load_src = (argc > 2 && argv[2][0]) ? argv[2] : "mods.mobile.load";
	assert(app_dir != NULL && app_dir[0] != '\0');

	char data_tmpl[] = "/tmp/axil_static_app_XXXXXX";
	char *data_dir = mkdtemp(data_tmpl);
	assert(data_dir != NULL);

	char htdocs_src[1024], mods_load_dst[1024], var_dir[1024];
	char allow_src[1024], allow_dst[1024];
	snprintf(htdocs_src, sizeof(htdocs_src), "%s/htdocs", app_dir);
	snprintf(mods_load_dst, sizeof(mods_load_dst), "%s/mods.load", data_dir);
	snprintf(var_dir, sizeof(var_dir), "%s/var", data_dir);
	snprintf(allow_src, sizeof(allow_src), "%s/serve.allow", app_dir);
	snprintf(allow_dst, sizeof(allow_dst), "%s/serve.allow", data_dir);

	assert(mkdir(var_dir, 0755) == 0);
	copy_file(mods_load_src, mods_load_dst);

	struct stat st;
	if (stat(allow_src, &st) == 0 && S_ISREG(st.st_mode))
		copy_file(allow_src, allow_dst);

	const char *seed_dir = getenv("SEED_DIR");
	if (seed_dir && seed_dir[0]) {
		char seed_src[1280], seed_dst[1280];
		const char *base = strrchr(seed_dir, '/');
		base = base ? base + 1 : seed_dir;
		if (seed_dir[0] == '/')
			snprintf(seed_src, sizeof(seed_src), "%s", seed_dir);
		else
			snprintf(seed_src, sizeof(seed_src), "%s/%s", app_dir, seed_dir);
		snprintf(seed_dst, sizeof(seed_dst), "%s/%s", var_dir, base);
		if (stat(seed_src, &st) == 0 && S_ISDIR(st.st_mode))
			assert(symlink(seed_src, seed_dst) == 0);
	}

	int port1 = app_start(data_dir, htdocs_src, 0);
	assert(port1 > 0);

	static unsigned char resp[262144];
	int checked = 0;
	if (argc > 3) {
		for (int i = 3; i < argc; i++) {
			int n = http_get_raw(port1, argv[i], resp, sizeof(resp));
			assert(n > 0);
			if (strstr((const char *)resp, "200 OK") == NULL) {
				fprintf(stderr, "FAIL %s: %.200s\n", argv[i], (const char *)resp);
				assert(0);
			}
			checked++;
		}
	} else {
		int n = http_get_raw(port1, "/", resp, sizeof(resp));
		assert(n > 0);
		assert(strstr((const char *)resp, "200 OK") != NULL ||
		       strstr((const char *)resp, "302 ") != NULL);
		checked = 1;
	}

	app_stop();
	assert(app_port() == 0);

	int port2 = app_start(data_dir, htdocs_src, 0);
	assert(port2 > 0);
	const char *recheck = (argc > 3) ? argv[3] : "/";
	int n2 = http_get_raw(port2, recheck, resp, sizeof(resp));
	assert(n2 > 0 && (strstr((const char *)resp, "200 OK") != NULL ||
			  strstr((const char *)resp, "302 ") != NULL));

	app_stop();
	assert(app_port() == 0);

	char cmd[1200];
	snprintf(cmd, sizeof(cmd), "rm -rf '%s'", data_dir);
	if (system(cmd) != 0)
		fprintf(stderr, "warning: failed to remove temp dir %s\n", data_dir);

	printf("test_app_static_embed: PASS (port1=%d, port2=%d, checked=%d routes, ZERO-dlopen)\n",
	       port1, port2, checked);
	return 0;
}
