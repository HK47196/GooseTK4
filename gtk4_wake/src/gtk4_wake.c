#include <glib.h>
#include <stdint.h>

/* Must match gs_gtk4_wake_token in ../src/gtk4_shim.c. */
typedef struct {
    GMainContext *ctx;
    gint pending;
    gint alive;
} gs_gtk4_wake_token;

void gs_gtk4_wake_signal(uint64_t tok_ptr) {
    if (tok_ptr == 0) return;
    gs_gtk4_wake_token *tok = (gs_gtk4_wake_token *)(uintptr_t)tok_ptr;
    if (g_atomic_int_get(&tok->alive) == 0) return;
    g_atomic_int_set(&tok->pending, 1);
    g_main_context_wakeup(tok->ctx);
}
