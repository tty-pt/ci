#define XY_MEM_MODULE 1
#include <stdio.h>
#include <ttypt/axil.h>
#include <ttypt/xy-mod.h>

XY_DECL(int, static_dep_compute, int, x);

static int
static_ssr_handler(socket_t cfd, char *body)
{
	(void)body;
	int val = static_dep_compute(4);
	char buf[64];
	snprintf(buf, sizeof(buf), "static-ssr-ok:%d", val);
	axil_respond_plain(cfd, 200, buf);
	return 0;
}

static int
static_app_entry(const xy_mem_reg_t *xy_reg_)
{
	int rc = xy_reg_->bind_ctx(&xy, XY_CTX_ABI_DESC);
	if (rc != XY_OK)
		return rc;
	/* Path-qualified xy_load must reuse the registered in-memory "static_dep"
	 * without touching dlopen() — zero .so files exist on disk. */
	rc = xy_load("./mods/static_dep/static_dep");
	if (rc != XY_OK)
		return rc;
	axil_register_handler("GET:/static-ssr", static_ssr_handler);
	return XY_OK;
}

const xy_mem_mod_t xy_mem_static_app = {
	.name  = "static_app",
	.entry = static_app_entry,
};
