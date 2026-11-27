#define _POSIX_C_SOURCE 200809L

#include "axil_embed.h"

#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef AXIL_EMBED_LINK_AXIL
#include <pwd.h>
#include <ttypt/axil.h>
#include <ttypt/xy.h>

extern void xy_register_all_static(void) __attribute__((weak));

/*
 * Host-side XY hook definitions & weak axil bridge implementations.
 * Matches standalone external/axil/src/axil.c so embedded XY modules
 * chat, nd) receive identical lifecycle and request callbacks in-process.
 */
XY_DECL(const char *, get_session_user, const char *, token);

XY_DEF(int, on_axil_post_chroot, void);
XY_DEF(int, on_axil_exit, int, i);
XY_DEF(int, on_axil_update, unsigned long long, dt);
XY_DEF(int, on_axil_vim, socket_t, fd, int, argc, char **, argv);
XY_DEF(int, on_axil_command, socket_t, fd, int, argc, char **, argv);
XY_DEF(int, on_axil_flush, socket_t, fd, int, argc, char **, argv);
XY_DEF(int, on_axil_connect, socket_t, fd);
XY_DEF(int, on_axil_disconnect, socket_t, fd);
XY_DEF(int, on_axil_tick, socket_t, fd);
XY_DEF(int, on_axil_parse, socket_t, fd, unsigned char *, input, int, nread);

static int
find_cookie_val(const char *cookie, const char *name, char *out, size_t out_len)
{
	if (!cookie || !name || !out || out_len == 0)
		return -1;
	size_t nlen = strlen(name);
	const char *p = cookie;
	while (p && *p) {
		while (*p == ' ' || *p == '\t')
			p++;
		const char *eq = strchr(p, '=');
		if (!eq)
			break;
		if ((size_t)(eq - p) == nlen && strncmp(p, name, nlen) == 0) {
			eq++;
			const char *end = strchr(eq, ';');
			size_t len = end ? (size_t)(end - eq) : strlen(eq);
			if (len >= out_len)
				len = out_len - 1;
			memcpy(out, eq, len);
			out[len] = '\0';
			return 0;
		}
		p = strchr(eq, ';');
		if (p)
			p++;
	}
	return -1;
}

char *
axil_auth_check(socket_t fd)
{
	static char token[BUFSIZ];
	char cookie[ENV_VALUE_LEN];
	const char *username;

	if (axil_env_get(fd, cookie, sizeof(cookie), "HTTP_COOKIE"))
		return NULL;

	char cookie_name[64] = "QSESSION";
	const char *env_cookie = getenv("AXIL_COOKIE_NAME");
	if (env_cookie && *env_cookie) {
		snprintf(cookie_name, sizeof(cookie_name), "%s", env_cookie);
	} else if (axil_config.port != 0 && axil_config.port != 80 &&
	           axil_config.port != 443 && axil_config.port != 8080) {
		snprintf(cookie_name, sizeof(cookie_name), "QSESSION_%u",
			 axil_config.port);
	}

	if (find_cookie_val(cookie, cookie_name, token, sizeof(token)) == 0) {
		username = get_session_user(token);
		if (username)
			return (char *)username;
	}
	if (strcmp(cookie_name, "QSESSION") != 0 &&
	    find_cookie_val(cookie, "QSESSION", token, sizeof(token)) == 0) {
		username = get_session_user(token);
		if (username)
			return (char *)username;
	}
	return NULL;
}

int  axil_post_chroot(void) { return on_axil_post_chroot(); }
int  axil_accept(socket_t fd) { (void)fd; return 0; }
void axil_update(unsigned long long dt) { (void)on_axil_update(dt); }
void axil_command(socket_t fd, int argc, char *argv[]) { (void)on_axil_command(fd, argc, argv); }
void axil_flush(socket_t fd, int argc, char *argv[]) { (void)on_axil_flush(fd, argc, argv); }
void axil_disconnect(socket_t fd) { (void)on_axil_disconnect(fd); }
void axil_fd_tick(socket_t fd) { (void)on_axil_tick(fd); }

void
axil_vim(socket_t fd, int argc, char *argv[])
{
	if (!(axil_flags(fd) & DF_AUTHENTICATED))
		return;
	(void)on_axil_vim(fd, argc, argv);
}

int
axil_connect(socket_t fd)
{
	if (axil_config.flags & AXIL_AUTOAUTH) {
		struct passwd *pw = getpwuid(geteuid());
		axil_auth(fd, (pw && pw->pw_name) ? pw->pw_name : "root");
		if (FD_VALID(fd))
			axil_set_flags(fd, axil_flags(fd) | DF_AUTH_AUTO);
	}
	(void)on_axil_connect(fd);
	return !!(axil_config.flags & AXIL_AUTOAUTH);
}

int
axil_parse(socket_t fd, unsigned char *input, int nread)
{
	return on_axil_parse(fd, input, nread);
}
#endif /* AXIL_EMBED_LINK_AXIL */

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  g_cond = PTHREAD_COND_INITIALIZER;
static pthread_t       g_thread;
static int             g_state = 0; /* 0=stopped, 1=starting, 2=running, 3=stopping */
static int             g_port = 0;
static int             g_requested_port = 0;
static char            g_data_dir[1024];
static char            g_asset_dir[1024];
static char            g_boot_mods[2048];
#ifdef AXIL_EMBED_LINK_AXIL
static int             g_mods_loaded = 0;
#endif

void
app_set_boot_mods(const char *mods)
{
	pthread_mutex_lock(&g_lock);
	if (mods && mods[0])
		snprintf(g_boot_mods, sizeof(g_boot_mods), "%s", mods);
	else
		g_boot_mods[0] = '\0';
	pthread_mutex_unlock(&g_lock);
}

#ifdef AXIL_EMBED_LINK_AXIL
static void
copy_file_if_missing(const char *src, const char *dst)
{
	struct stat st;
	if (stat(dst, &st) == 0)
		return;

	FILE *in = fopen(src, "rb");
	if (!in)
		return;
	FILE *out = fopen(dst, "wb");
	if (!out) {
		fclose(in);
		return;
	}

	char buf[8192];
	size_t n;
	while ((n = fread(buf, 1, sizeof(buf), in)) > 0) {
		if (fwrite(buf, 1, n, out) != n)
			break;
	}
	fclose(out);
	fclose(in);
}

static void
seed_dir_recursive(const char *src_dir, const char *dst_dir, int depth)
{
	if (depth > 16)
		return;
	DIR *d = opendir(src_dir);
	if (!d)
		return;

	(void)mkdir(dst_dir, 0755);

	struct dirent *ent;
	while ((ent = readdir(d)) != NULL) {
		if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0)
			continue;
		char spath[1400], dpath[1400];
		if (snprintf(spath, sizeof(spath), "%s/%s", src_dir, ent->d_name) >= (int)sizeof(spath) ||
		    snprintf(dpath, sizeof(dpath), "%s/%s", dst_dir, ent->d_name) >= (int)sizeof(dpath))
			continue;

		struct stat st;
		if (stat(spath, &st) != 0)
			continue;
		if (S_ISDIR(st.st_mode))
			seed_dir_recursive(spath, dpath, depth + 1);
		else if (S_ISREG(st.st_mode))
			copy_file_if_missing(spath, dpath);
	}
	closedir(d);
}

static void
prepare_sandbox(const char *data_dir, const char *asset_dir)
{
	char path[1200];
	char var_dir[1200];
	struct stat st;

	(void)mkdir(data_dir, 0755);

	if (snprintf(var_dir, sizeof(var_dir), "%s/var", data_dir) < (int)sizeof(var_dir))
		(void)mkdir(var_dir, 0755);

	if (asset_dir && asset_dir[0] &&
	    snprintf(path, sizeof(path), "%s/htdocs", data_dir) < (int)sizeof(path) &&
	    strcmp(path, asset_dir) != 0)
	{
		if (lstat(path, &st) == 0) {
			if (S_ISLNK(st.st_mode)) {
				(void)unlink(path);
				if (symlink(asset_dir, path) != 0) {
					/* best-effort link refresh */
				}
			}
		} else if (errno == ENOENT) {
			if (symlink(asset_dir, path) != 0) {
				/* best-effort asset link */
			}
		}
	}

	/* First-run seed: copy bundled seed/ entries into data_dir/var without
	 * overwriting existing user data. Checks <asset_dir>/seed first, then
	 * <asset_dir>/../seed (matches staged layout build/assets/{htdocs,seed}). */
	if (asset_dir && asset_dir[0]) {
		char seed_path[1200];
		if (snprintf(seed_path, sizeof(seed_path), "%s/seed", asset_dir) < (int)sizeof(seed_path) &&
		    stat(seed_path, &st) == 0 && S_ISDIR(st.st_mode))
		{
			seed_dir_recursive(seed_path, var_dir, 0);
		} else if (snprintf(seed_path, sizeof(seed_path), "%s/../seed", asset_dir) < (int)sizeof(seed_path) &&
			   stat(seed_path, &st) == 0 && S_ISDIR(st.st_mode))
		{
			seed_dir_recursive(seed_path, var_dir, 0);
		}

		/* Seed mods.load and serve.allow from bundled assets if not already present. */
		if (snprintf(path, sizeof(path), "%s/mods.load", data_dir) < (int)sizeof(path) &&
		    stat(path, &st) != 0 && errno == ENOENT)
		{
			if (snprintf(seed_path, sizeof(seed_path), "%s/../mods.load", asset_dir) < (int)sizeof(seed_path) &&
			    stat(seed_path, &st) == 0 && S_ISREG(st.st_mode))
				copy_file_if_missing(seed_path, path);
		}
		if (snprintf(path, sizeof(path), "%s/serve.allow", data_dir) < (int)sizeof(path) &&
		    stat(path, &st) != 0 && errno == ENOENT)
		{
			if (snprintf(seed_path, sizeof(seed_path), "%s/../serve.allow", asset_dir) < (int)sizeof(seed_path) &&
			    stat(seed_path, &st) == 0 && S_ISREG(st.st_mode))
				copy_file_if_missing(seed_path, path);
		}
	}

	if (snprintf(path, sizeof(path), "%s/serve.allow", data_dir) < (int)sizeof(path) &&
	    stat(path, &st) != 0 && errno == ENOENT)
	{
		FILE *f = fopen(path, "wb");
		if (f) {
			static const char default_allow[] =
				"htdocs /*.css\n"
				"htdocs /*.js\n"
				"htdocs /*.wasm\n"
				"htdocs /*.txt\n"
				"htdocs /*.gguf\n"
				"htdocs /*.png\n"
				"htdocs /*.svg\n"
				"htdocs /*.ico\n"
				"htdocs /models/*\n"
				"htdocs /vendor/*\n";
			(void)fwrite(default_allow, 1, sizeof(default_allow) - 1, f);
			(void)fclose(f);
		}
	}
}

static void
load_boot_mods_once(void)
{
	if (g_mods_loaded)
		return;
	g_mods_loaded = 1;

	xy_init();
	if (xy_register_all_static)
		xy_register_all_static();

	const char *mods = g_boot_mods[0] ? g_boot_mods : getenv("AXIL_EMBED_MODS");
	if (mods && mods[0]) {
		char *copy = strdup(mods);
		if (copy) {
			char *p = copy;
			char *sep;
			do {
				sep = strchr(p, ':');
				if (sep)
					*sep = '\0';
				if (p[0])
					(void)xy_load(p);
				if (sep) {
					*sep = ':';
					p = sep + 1;
				}
			} while (sep);
			free(copy);
		}
	}
}

void
axil_post_bind(void)
{
	pthread_mutex_lock(&g_lock);
	g_port = (int)axil_config.port;
	g_state = 2;
	pthread_cond_broadcast(&g_cond);
	pthread_mutex_unlock(&g_lock);
}
#else
static int
bind_loopback_probe(int requested_port)
{
	int fd = socket(AF_INET, SOCK_STREAM, 0);
	if (fd < 0)
		return -1;

	int opt = 1;
	setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

	struct sockaddr_in addr;
	memset(&addr, 0, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	addr.sin_port = htons((uint16_t)requested_port);

	if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
		close(fd);
		return -1;
	}

	socklen_t len = sizeof(addr);
	if (getsockname(fd, (struct sockaddr *)&addr, &len) < 0) {
		close(fd);
		return -1;
	}

	int bound = ntohs(addr.sin_port);
	close(fd);
	return bound;
}
#endif

static void *
embed_thread_main(void *arg)
{
	(void)arg;
#ifdef AXIL_EMBED_LINK_AXIL
	prepare_sandbox(g_data_dir, g_asset_dir);

	if (chdir(g_data_dir) != 0) {
		pthread_mutex_lock(&g_lock);
		g_port = 0;
		g_state = 0;
		pthread_cond_broadcast(&g_cond);
		pthread_mutex_unlock(&g_lock);
		return NULL;
	}

	axil_config.chroot = g_data_dir;
	axil_config.port = (unsigned)g_requested_port;
	axil_config.flags = AXIL_LOOPBACK;

	load_boot_mods_once();

	axil_main();
	(void)on_axil_exit(0);

	pthread_mutex_lock(&g_lock);
	if (g_state == 1) {
		g_port = 0;
		g_state = 0;
		pthread_cond_broadcast(&g_cond);
	}
	pthread_mutex_unlock(&g_lock);
#else
	int bound = bind_loopback_probe(g_requested_port);
	pthread_mutex_lock(&g_lock);
	if (bound <= 0) {
		g_port = 0;
		g_state = 0;
		pthread_cond_broadcast(&g_cond);
		pthread_mutex_unlock(&g_lock);
		return NULL;
	}
	g_port = bound;
	g_state = 2;
	pthread_cond_broadcast(&g_cond);
	while (g_state == 2)
		pthread_cond_wait(&g_cond, &g_lock);
	pthread_mutex_unlock(&g_lock);
#endif
	return NULL;
}

int
app_start(const char *data_dir, const char *asset_dir, int port)
{
	pthread_mutex_lock(&g_lock);
	if (g_state == 2) {
		int p = g_port;
		pthread_mutex_unlock(&g_lock);
		return p;
	}
	if (g_state != 0) {
		pthread_mutex_unlock(&g_lock);
		return -1;
	}

	snprintf(g_data_dir, sizeof(g_data_dir), "%s",
		 (data_dir && data_dir[0]) ? data_dir : ".");
	snprintf(g_asset_dir, sizeof(g_asset_dir), "%s",
		 (asset_dir && asset_dir[0]) ? asset_dir : "");

	g_requested_port = port > 0 ? port : 0;
	g_port = 0;
	g_state = 1;

	/* Mobile OSes give secondary pthreads tiny stacks (512 KiB on iOS,
	 * 1 MiB on Android bionic). Reserve an 8 MiB demand-paged stack to
	 * match desktop Linux main-thread expectations for request handlers. */
	pthread_attr_t attr;
	pthread_attr_init(&attr);
	(void)pthread_attr_setstacksize(&attr, 8u * 1024u * 1024u);
	int rc = pthread_create(&g_thread, &attr, embed_thread_main, NULL);
	pthread_attr_destroy(&attr);
	if (rc != 0) {
		g_state = 0;
		pthread_mutex_unlock(&g_lock);
		return -1;
	}

	while (g_state == 1)
		pthread_cond_wait(&g_cond, &g_lock);

	int bound = (g_state == 2) ? g_port : -1;
	pthread_mutex_unlock(&g_lock);
	if (bound <= 0)
		pthread_join(g_thread, NULL);
	return bound;
}

void
app_stop(void)
{
	pthread_mutex_lock(&g_lock);
	if (g_state == 0) {
		pthread_mutex_unlock(&g_lock);
		return;
	}
	g_state = 3;
#ifdef AXIL_EMBED_LINK_AXIL
	axil_stop();
#else
	pthread_cond_broadcast(&g_cond);
#endif
	pthread_mutex_unlock(&g_lock);

	pthread_join(g_thread, NULL);

	pthread_mutex_lock(&g_lock);
	g_state = 0;
	g_port = 0;
	pthread_mutex_unlock(&g_lock);
}

int
app_port(void)
{
	pthread_mutex_lock(&g_lock);
	int p = (g_state == 2) ? g_port : 0;
	pthread_mutex_unlock(&g_lock);
	return p;
}
