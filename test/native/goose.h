#pragma once

/* Native tests capture the bytes written to a Goose output array. The JIT
 * and AOT integration tests exercise the actual compiler-provided ABI. */
typedef GByteArray *gs_rref;
static inline void gs_bld_append(gs_rref out, const void *data, int64_t n) {
    g_assert_cmpint(n, >=, 0);
    g_assert_cmpuint(n, <=, G_MAXUINT);
    g_byte_array_append(out, data, (guint)n);
}
