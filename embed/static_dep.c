#define XY_MEM_MODULE 1
#include <ttypt/xy-mod.h>

XY_IMPL(int, static_dep_compute, int, x)
{
	return x * 10 + 7;
}

static int
static_dep_entry(const xy_mem_reg_t *xy_reg_)
{
	int rc = xy_reg_->bind_ctx(&xy, XY_CTX_ABI_DESC);
	if (rc != XY_OK)
		return rc;
	return XY_MEM_EXPORT(static_dep_compute);
}

const xy_mem_mod_t xy_mem_static_dep = {
	.name  = "static_dep",
	.entry = static_dep_entry,
};
