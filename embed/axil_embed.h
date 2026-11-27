#ifndef AXIL_EMBED_H
#define AXIL_EMBED_H

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Optional colon-separated list of XY module paths to load on app_start()
 * (equivalent to `axil -m`, e.g. "mods/core/core"). Pass NULL or "" to clear.
 * If not set explicitly, AXIL_EMBED_MODS in the environment is consulted.
 */
void app_set_boot_mods(const char *mods);

/*
 * Start the embedded axil + xylem + hyle/corm runtime in-process on a
 * background thread bound to 127.0.0.1:<port> (pass 0 for an ephemeral port).
 *
 * data_dir:  writable app data directory (e.g. Context.getFilesDir() or
 *            NSApplicationSupportDirectory). NULL defaults to ".".
 * asset_dir: read-only bundled assets (WASM, CSS, JS, optional seed/ tree).
 *            NULL defaults to "".
 *
 * Returns the bound port (> 0) on success, or -1 on error.
 */
int app_start(const char *data_dir, const char *asset_dir, int port);

/* Stop the embedded runtime and join its background thread. */
void app_stop(void);

/* Return the currently bound port, or 0 if not running. */
int app_port(void);

#ifdef __cplusplus
}
#endif

#endif /* AXIL_EMBED_H */
