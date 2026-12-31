#include "gtk4_internal.h"

#define GS_GTK4_INIT_SLOT_CAP 256u
#define GS_GTK4_MAX_SLOTS 1048575u /* 20-bit index limit */
#define GS_GTK4_POLL_DRAIN_BUDGET 64

#define GS_GTK4_POLL_QUIT 0
#define GS_GTK4_POLL_EVENT 1
#define GS_GTK4_POLL_IDLE 2
#define GS_GTK4_POLL_WAKE 3

enum {
    GS_STATE_UNINIT = 0,
    GS_STATE_ACTIVE = 1,
    GS_STATE_SHUTDOWN = 2
};

typedef struct {
    GMainContext *ctx;
    gint pending;
    gint alive;
} gs_gtk4_wake_token;

typedef struct {
    GObject *obj;
    uint32_t gen;
    uint32_t next_free;
    uint8_t alive;
    uint8_t borrowed;
    uint8_t is_window;
    uint8_t confirm_close;
    uint8_t close_pending;
    int32_t close_tag;
} gs_gtk4_slot;

typedef struct {
    uint32_t handle;
    int32_t tag;
} gs_gtk4_cb_data;

static int g_state = GS_STATE_UNINIT;
static GCancellable *g_cancel = NULL;

static gs_gtk4_slot *g_slots = NULL;
static uint32_t g_slot_cap = 0;
static uint32_t g_free_head = 0;

static GHashTable *g_timers = NULL; /* GUINT_TO_POINTER(source_id) -> GINT_TO_POINTER(tag) */
static GQueue g_events = G_QUEUE_INIT;
static gs_gtk4_qitem g_last;

static int32_t g_open_windows = 0;
static int32_t g_quit_requested = 0;
static GQuark g_handle_quark = 0;
static GQuark g_action_group_quark = 0;

static gs_gtk4_wake_token g_wake_token = { NULL, 0, 0 };

static uint32_t encode_handle(uint32_t idx, uint32_t gen) {
    return ((gen & 0xFFFu) << 20) | (idx & 0xFFFFFu);
}

static uint32_t handle_idx(uint32_t h) {
    return h & 0xFFFFFu;
}

static uint32_t handle_gen(uint32_t h) {
    return (h >> 20) & 0xFFFu;
}

char *gs_gtk4_dup_cstr(gs_gtk4_bytes b) {
    if (b.len <= 0 || !b.data) {
        char *empty = (char *)malloc(1);
        if (empty) empty[0] = '\0';
        return empty;
    }
    char *s = (char *)malloc((size_t)b.len + 1);
    if (!s) return NULL;
    memcpy(s, b.data, (size_t)b.len);
    s[b.len] = '\0';
    return s;
}

void gs_gtk4_append_cstr(gs_rref out, const char *text) {
    if (!text) return;
    size_t len = strlen(text);
    if (len > 0) {
        gs_bld_append(out, text, (int64_t)len);
    }
}

bool gs_gtk4_valid_text(gs_gtk4_bytes b) {
    if (b.len < 0) return false;
    if (b.len == 0) return true;
    if (!b.data) return false;
    if (memchr(b.data, '\0', (size_t)b.len) != NULL) return false;
    return g_utf8_validate((const char *)b.data, (gssize)b.len, NULL) ? true : false;
}

static char **split_lines_dup(gs_gtk4_bytes b, size_t *out_count) {
    if (out_count) *out_count = 0;
    if (b.len <= 0 || !b.data) return NULL;
    size_t count = 1;
    for (int64_t i = 0; i < b.len; i++) {
        if (b.data[i] == '\n') count++;
    }
    char **arr = (char **)g_malloc0((count + 1) * sizeof(char *));
    size_t idx = 0;
    int64_t start = 0;
    for (int64_t i = 0; i <= b.len; i++) {
        if (i == b.len || b.data[i] == '\n') {
            int64_t len = i - start;
            if (len > 0) {
                arr[idx++] = g_strndup((const char *)(b.data + start), (gsize)len);
            }
            start = i + 1;
        }
    }
    arr[idx] = NULL;
    if (out_count) *out_count = idx;
    return arr;
}

bool gs_gtk4_active(void) {
    return g_state == GS_STATE_ACTIVE;
}

GCancellable *gs_gtk4_cancel_token(void) {
    return g_cancel;
}

static void clear_payload(gs_gtk4_qitem *item) {
    g_free(item->str);
    g_clear_pointer(&item->bytes, g_bytes_unref);
    g_clear_pointer(&item->paths, g_ptr_array_unref);
    *item = (gs_gtk4_qitem){0};
}

void gs_gtk4_enqueue(gs_gtk4_qitem item) {
    if (!gs_gtk4_active() ||
        (item.require_live_source && !gs_gtk4_resolve_obj(item.ev.source))) {
        clear_payload(&item);
        return;
    }
    if (item.notification) {
        for (GList *l = g_events.tail; l; l = l->prev) {
            gs_gtk4_qitem *it = l->data;
            if (it->notification == item.notification && it->ev.kind == item.ev.kind &&
                it->ev.source == item.ev.source && it->ev.tag == item.ev.tag) {
                clear_payload(it);
                *it = item;
                return;
            }
        }
    }
    gs_gtk4_qitem *it = g_new(gs_gtk4_qitem, 1);
    *it = item;
    g_queue_push_tail(&g_events, it);
}

static void event_push(int32_t kind, uint32_t source, int32_t tag, int32_t int_val,
                       double f64_val, const char *str_val, bool coalesce) {
    gs_gtk4_enqueue((gs_gtk4_qitem){
        .ev = {kind, source, tag, int_val, f64_val},
        .str = g_strdup(str_val),
        .notification = coalesce ? 1 : 0
    });
}

static bool event_pop(gs_gtk4_event *out) {
    gs_gtk4_qitem *it;
    while ((it = g_queue_pop_head(&g_events))) {
        uint32_t source = it->ev.source;
        bool valid = !it->require_live_source || gs_gtk4_resolve_obj(source);
        if (it->ev.kind == GS_GTK4_EVENT_TIMER) {
            valid = g_timers && g_hash_table_contains(g_timers, GUINT_TO_POINTER(source));
        } else if (it->ev.kind == GS_GTK4_EVENT_CLOSE_REQUESTED) {
            uint32_t idx = handle_idx(source);
            valid = gs_gtk4_resolve_obj(source) && g_slots[idx].confirm_close;
            if (valid) g_slots[idx].close_pending = 0;
        }
        if (!valid) {
            clear_payload(it);
            g_free(it);
            continue;
        }
        clear_payload(&g_last);
        g_last = *it;
        *out = it->ev;
        g_free(it);
        return true;
    }
    return false;
}

static void events_clear(void) {
    gs_gtk4_qitem *it;
    while ((it = g_queue_pop_head(&g_events))) {
        clear_payload(it);
        g_free(it);
    }
    clear_payload(&g_last);
}

static bool grow_slots(void) {
    uint32_t old_cap = g_slot_cap;
    uint32_t new_cap = (old_cap == 0) ? GS_GTK4_INIT_SLOT_CAP : (old_cap * 2u);
    if (new_cap > GS_GTK4_MAX_SLOTS) new_cap = GS_GTK4_MAX_SLOTS;
    if (new_cap <= old_cap) return false;

    gs_gtk4_slot *grown = (gs_gtk4_slot *)g_realloc(g_slots, (gsize)new_cap * sizeof(gs_gtk4_slot));
    if (!grown) return false;
    g_slots = grown;

    uint32_t first_new = (old_cap == 0) ? 1u : old_cap;
    memset(&g_slots[old_cap], 0, (gsize)(new_cap - old_cap) * sizeof(gs_gtk4_slot));
    for (uint32_t i = new_cap - 1; i >= first_new; i--) {
        g_slots[i].gen = 1;
        g_slots[i].next_free = g_free_head;
        g_free_head = i;
        if (i == first_new) break;
    }
    g_slot_cap = new_cap;
    return true;
}

GObject *gs_gtk4_resolve_obj(uint32_t h) {
    if (h == 0 || !g_slots) return NULL;
    uint32_t idx = handle_idx(h);
    uint32_t gen = handle_gen(h);
    if (idx == 0 || idx >= g_slot_cap) return NULL;
    gs_gtk4_slot *s = &g_slots[idx];
    if (!s->alive || (s->gen & 0xFFFu) != gen) return NULL;
    return s->obj;
}

static uint32_t lookup_handle(GObject *obj) {
    if (!obj || !g_handle_quark) return 0;
    uint32_t h = GPOINTER_TO_UINT(g_object_get_qdata(obj, g_handle_quark));
    return (h != 0 && gs_gtk4_resolve_obj(h) == obj) ? h : 0;
}

static void borrowed_gone(gpointer data, GObject *obj) {
    uint32_t h = GPOINTER_TO_UINT(data);
    if (gs_gtk4_resolve_obj(h) != obj) return;
    /* The object is finalizing, so release only the slot and registrations. */
    g_slots[handle_idx(h)].obj = NULL;
    gs_gtk4_release_slot(h);
}

void gs_gtk4_release_slot(uint32_t h) {
    if (h == 0 || !g_slots) return;
    uint32_t idx = handle_idx(h);
    uint32_t gen = handle_gen(h);
    if (idx == 0 || idx >= g_slot_cap) return;
    gs_gtk4_slot *s = &g_slots[idx];
    if (!s->alive || (s->gen & 0xFFFu) != gen) return;
    GObject *obj = s->obj;
    bool borrowed = s->borrowed;
    s->borrowed = 0;
    s->obj = NULL;
    s->alive = 0;
    s->is_window = 0;
    s->confirm_close = 0;
    s->close_pending = 0;
    s->close_tag = 0;
    s->gen = (s->gen + 1) & 0xFFFu;
    /* Retire the slot on generation wrap. A stale key filter, queued result
     * or weak handle must never identify a different object after churn. */
    if (s->gen) {
        s->next_free = g_free_head;
        g_free_head = idx;
    }
    gs_gtk4_disconnect_owner(h);
    if (obj) {
        if (borrowed) {
            g_object_weak_unref(obj, borrowed_gone, GUINT_TO_POINTER(h));
            g_object_set_qdata(obj, g_handle_quark, NULL);
            return;
        }
        if (GTK_IS_CSS_PROVIDER(obj)) {
            GdkDisplay *display = gdk_display_get_default();
            if (display) {
                gtk_style_context_remove_provider_for_display(display, GTK_STYLE_PROVIDER(obj));
            }
        }
        if (g_handle_quark) {
            g_object_set_qdata(obj, g_handle_quark, NULL);
        }
        g_object_unref(obj);
    }
}

bool gs_gtk4_widget_is_valid(uint32_t id) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    return (obj != NULL && GTK_IS_WIDGET(obj)) ? true : false;
}

void gs_gtk4_widget_release(uint32_t id) {
    if (id == 0 || !g_slots) return;
    uint32_t idx = handle_idx(id);
    uint32_t gen = handle_gen(id);
    if (idx == 0 || idx >= g_slot_cap) return;
    gs_gtk4_slot *s = &g_slots[idx];
    if (!s->alive || (s->gen & 0xFFFu) != gen) return;
    if (s->is_window && s->obj && GTK_IS_WINDOW(s->obj)) {
        GtkWindow *win = GTK_WINDOW(g_object_ref(s->obj));
        s->is_window = 0;
        s->confirm_close = 0;
        s->close_pending = 0;
        if (g_open_windows > 0) g_open_windows--;
        gs_gtk4_release_slot(id);
        gtk_window_destroy(win);
        g_object_unref(win);
        return;
    }
    gs_gtk4_release_slot(id);
}

static void mark_window_closed(uint32_t handle, int32_t tag) {
    if (!g_slots) return;
    uint32_t idx = handle_idx(handle);
    uint32_t gen = handle_gen(handle);
    if (idx == 0 || idx >= g_slot_cap) return;
    gs_gtk4_slot *s = &g_slots[idx];
    if (s->alive && (s->gen & 0xFFFu) == gen && s->is_window) {
        s->is_window = 0;
        s->confirm_close = 0;
        s->close_pending = 0;
        if (g_open_windows > 0) g_open_windows--;
        event_push(GS_GTK4_EVENT_WINDOW_CLOSE, handle, tag, 0, 0.0, NULL, false);
        if (g_open_windows == 0) {
            g_quit_requested = 1;
        }
    }
}

static gs_gtk4_cb_data *make_cb_data(uint32_t handle, int32_t tag) {
    gs_gtk4_cb_data *cb = (gs_gtk4_cb_data *)g_malloc(sizeof(gs_gtk4_cb_data));
    cb->handle = handle;
    cb->tag = tag;
    return cb;
}

static void free_cb_data(gpointer data, GClosure *closure) {
    (void)closure;
    g_free(data);
}

static gboolean on_window_close_request(GtkWindow *window, gpointer user_data) {
    gs_gtk4_cb_data *cb = (gs_gtk4_cb_data *)user_data;
    if (g_state != GS_STATE_ACTIVE || !g_slots) return FALSE;
    uint32_t idx = handle_idx(cb->handle);
    uint32_t gen = handle_gen(cb->handle);
    if (idx > 0 && idx < g_slot_cap) {
        gs_gtk4_slot *s = &g_slots[idx];
        if (s->alive && (s->gen & 0xFFFu) == gen && s->confirm_close) {
            if (!s->close_pending) {
                s->close_pending = 1;
                event_push(GS_GTK4_EVENT_CLOSE_REQUESTED, cb->handle, s->close_tag, 0, 0.0, NULL, false);
            }
            g_main_context_wakeup(NULL);
            return TRUE; /* Veto close until Goose confirms and calls force_close. */
        }
    }
    if (gtk_window_get_hide_on_close(window)) {
        return FALSE;
    }
    mark_window_closed(cb->handle, cb->tag);
    gs_gtk4_release_slot(cb->handle);
    return FALSE;
}

static void on_window_destroy(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    gs_gtk4_cb_data *cb = (gs_gtk4_cb_data *)user_data;
    if (g_state != GS_STATE_ACTIVE) return;
    mark_window_closed(cb->handle, cb->tag);
    gs_gtk4_release_slot(cb->handle);
}

static uint32_t register_object(GObject *obj, bool is_window, bool borrowed) {
    if (!obj || g_state != GS_STATE_ACTIVE) return 0;
    if (!g_handle_quark) {
        g_handle_quark = g_quark_from_static_string("goose-gtk4-handle");
    }
    uint32_t existing = lookup_handle(obj);
    if (existing != 0) {
        gs_gtk4_slot *s = &g_slots[handle_idx(existing)];
        if (s->borrowed && !borrowed) {
            g_object_weak_unref(obj, borrowed_gone, GUINT_TO_POINTER(existing));
            s->borrowed = 0;
            g_object_ref(obj);
        }
        return existing;
    }

    if (g_free_head == 0 && !grow_slots()) {
        return 0;
    }
    uint32_t idx = g_free_head;
    gs_gtk4_slot *s = &g_slots[idx];
    g_free_head = s->next_free;
    s->next_free = 0;
    if (s->gen == 0) s->gen = 1;
    s->borrowed = borrowed;
    s->obj = borrowed ? obj : g_object_ref_sink(obj);
    s->alive = 1;
    s->is_window = is_window ? 1 : 0;
    s->confirm_close = 0;
    s->close_pending = 0;
    s->close_tag = 0;
    uint32_t h = encode_handle(idx, s->gen);
    g_object_set_qdata(obj, g_handle_quark, GUINT_TO_POINTER(h));
    if (borrowed) g_object_weak_ref(obj, borrowed_gone, GUINT_TO_POINTER(h));

    if (is_window) {
        g_open_windows++;
        g_signal_connect_data(
            obj,
            "close-request",
            G_CALLBACK(on_window_close_request),
            make_cb_data(h, 0),
            free_cb_data,
            0
        );
        g_signal_connect_data(
            obj,
            "destroy",
            G_CALLBACK(on_window_destroy),
            make_cb_data(h, 0),
            free_cb_data,
            0
        );
    }
    return h;
}

uint32_t gs_gtk4_register_obj(GObject *obj, bool is_window) {
    return register_object(obj, is_window, false);
}

uint32_t gs_gtk4_borrow_widget(GtkWidget *widget) {
    /* Traversal must not keep discarded rows or GTK's private children alive. */
    return register_object(G_OBJECT(widget), false, true);
}

static gboolean on_poll_timeout(gpointer user_data) {
    int *timed_out = (int *)user_data;
    *timed_out = 1;
    return G_SOURCE_REMOVE;
}

/* ==================== GooseBuilderScope ==================== */

typedef struct {
    GClosure closure;
    uint32_t owner;
    int32_t tag;
} GooseSignalClosure;

static void goose_signal_marshal(
    GClosure *closure,
    GValue *return_value,
    guint n_param_values,
    const GValue *param_values,
    gpointer invocation_hint,
    gpointer marshal_data
) {
    (void)marshal_data;
    GooseSignalClosure *gc = (GooseSignalClosure *)closure;

    if (g_state != GS_STATE_ACTIVE) {
        if (return_value != NULL && G_VALUE_HOLDS_BOOLEAN(return_value)) {
            g_value_set_boolean(return_value, FALSE);
        }
        return;
    }

    GObject *emitter = NULL;
    if (n_param_values > 0 && G_VALUE_HOLDS_OBJECT(&param_values[0])) {
        emitter = G_OBJECT(g_value_get_object(&param_values[0]));
    }
    uint32_t src = lookup_handle(emitter);

    int32_t int_val = 0;
    double f64_val = 0.0;
    const char *str_val = NULL;

    if (emitter && GTK_IS_CHECK_BUTTON(emitter)) {
        int_val = gtk_check_button_get_active(GTK_CHECK_BUTTON(emitter)) ? 1 : 0;
    } else if (emitter && GTK_IS_SWITCH(emitter)) {
        int_val = gtk_switch_get_active(GTK_SWITCH(emitter)) ? 1 : 0;
    } else if (emitter && GTK_IS_SPIN_BUTTON(emitter)) {
        f64_val = gtk_spin_button_get_value(GTK_SPIN_BUTTON(emitter));
        int_val = gtk_spin_button_get_value_as_int(GTK_SPIN_BUTTON(emitter));
    } else if (emitter && GTK_IS_RANGE(emitter)) {
        f64_val = gtk_range_get_value(GTK_RANGE(emitter));
    } else if (emitter && GTK_IS_DROP_DOWN(emitter)) {
        guint sel = gtk_drop_down_get_selected(GTK_DROP_DOWN(emitter));
        int_val = (sel == GTK_INVALID_LIST_POSITION) ? -1 : (int32_t)sel;
    }

    if (n_param_values >= 2) {
        const GValue *arg = &param_values[1];
        if (G_VALUE_HOLDS_BOOLEAN(arg)) {
            int_val = g_value_get_boolean(arg) ? 1 : 0;
        } else if (G_VALUE_HOLDS_INT(arg)) {
            int_val = g_value_get_int(arg);
        } else if (G_VALUE_HOLDS_UINT(arg)) {
            int_val = (int32_t)g_value_get_uint(arg);
        } else if (G_VALUE_HOLDS_DOUBLE(arg)) {
            f64_val = g_value_get_double(arg);
        } else if (G_VALUE_HOLDS_FLOAT(arg)) {
            f64_val = (double)g_value_get_float(arg);
        } else if (G_VALUE_HOLDS_STRING(arg)) {
            str_val = g_value_get_string(arg);
        }
    }

    const GSignalInvocationHint *hint = (const GSignalInvocationHint *)invocation_hint;
    const char *sig_name = (hint && hint->signal_id) ? g_signal_name(hint->signal_id) : NULL;
    bool coalesce = (sig_name != NULL && strcmp(sig_name, "value-changed") == 0);

    gs_gtk4_enqueue((gs_gtk4_qitem){
        .ev = {GS_GTK4_EVENT_SIGNAL, gc->owner ? gc->owner : src, gc->tag, int_val, f64_val},
        .str = g_strdup(str_val),
        .notification = coalesce ? 1 : 0,
        .require_live_source = gc->owner != 0
    });

    if (return_value != NULL) {
        if (G_VALUE_HOLDS_BOOLEAN(return_value)) {
            g_value_set_boolean(return_value, FALSE);
        } else {
            g_warning(
                "gtk4: signal handler (tag=%d) expects non-boolean return type '%s'; leaving default",
                gc->tag,
                g_type_name(G_VALUE_TYPE(return_value))
            );
        }
    }
}

GClosure *gs_gtk4_signal_closure(uint32_t owner, int32_t tag) {
    GClosure *closure = g_closure_new_simple(sizeof(GooseSignalClosure), NULL);
    ((GooseSignalClosure *)closure)->owner = owner;
    ((GooseSignalClosure *)closure)->tag = tag;
    g_closure_set_marshal(closure, goose_signal_marshal);
    return closure;
}

#define GOOSE_TYPE_BUILDER_SCOPE (goose_builder_scope_get_type())
G_DECLARE_FINAL_TYPE(GooseBuilderScope, goose_builder_scope, GOOSE, BUILDER_SCOPE, GtkBuilderCScope)

struct _GooseBuilderScope {
    GtkBuilderCScope parent_instance;
    GHashTable *bindings; /* char* -> GINT_TO_POINTER(tag) */
};

static void goose_builder_scope_iface_init(GtkBuilderScopeInterface *iface);

G_DEFINE_TYPE_WITH_CODE(
    GooseBuilderScope,
    goose_builder_scope,
    GTK_TYPE_BUILDER_CSCOPE,
    G_IMPLEMENT_INTERFACE(GTK_TYPE_BUILDER_SCOPE, goose_builder_scope_iface_init)
)

static void goose_builder_scope_init(GooseBuilderScope *self) {
    self->bindings = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
}

static void goose_builder_scope_finalize(GObject *obj) {
    GooseBuilderScope *self = GOOSE_BUILDER_SCOPE(obj);
    g_clear_pointer(&self->bindings, g_hash_table_destroy);
    G_OBJECT_CLASS(goose_builder_scope_parent_class)->finalize(obj);
}

static void goose_builder_scope_class_init(GooseBuilderScopeClass *klass) {
    G_OBJECT_CLASS(klass)->finalize = goose_builder_scope_finalize;
}

static GClosure *goose_builder_scope_create_closure(
    GtkBuilderScope *scope,
    GtkBuilder *builder,
    const char *function_name,
    GtkBuilderClosureFlags flags,
    GObject *object,
    GError **error
) {
    (void)builder;
    if ((flags & ~GTK_BUILDER_CLOSURE_SWAPPED) != 0) {
        g_set_error(
            error,
            GTK_BUILDER_ERROR,
            GTK_BUILDER_ERROR_INVALID_ATTRIBUTE,
            "gtk4: unsupported GtkBuilderClosureFlags value 0x%x",
            (unsigned int)flags
        );
        return NULL;
    }

    gpointer found_val = NULL;
    GooseBuilderScope *self = GOOSE_BUILDER_SCOPE(scope);
    if (!function_name || !g_hash_table_lookup_extended(self->bindings, function_name, NULL, &found_val)) {
        g_set_error(
            error,
            GTK_BUILDER_ERROR,
            GTK_BUILDER_ERROR_INVALID_SIGNAL,
            "gtk4: unbound Blueprint/UI signal handler '%s'",
            function_name ? function_name : "(null)"
        );
        return NULL;
    }

    GClosure *closure = gs_gtk4_signal_closure(0, GPOINTER_TO_INT(found_val));
    if (object != NULL) {
        g_object_watch_closure(object, closure);
    }
    return closure;
}

static void goose_builder_scope_iface_init(GtkBuilderScopeInterface *iface) {
    iface->create_closure = goose_builder_scope_create_closure;
}

static GooseBuilderScope *goose_builder_scope_new(void) {
    return g_object_new(GOOSE_TYPE_BUILDER_SCOPE, NULL);
}

/* ==================== GooseRowItem (for GtkListView) ==================== */

#define GOOSE_TYPE_ROW_ITEM (goose_row_item_get_type())
G_DECLARE_FINAL_TYPE(GooseRowItem, goose_row_item, GOOSE, ROW_ITEM, GObject)

struct _GooseRowItem {
    GObject parent_instance;
    int64_t row_id;
    char *title;
    char *subtitle;
};

G_DEFINE_TYPE(GooseRowItem, goose_row_item, G_TYPE_OBJECT)

static void goose_row_item_finalize(GObject *obj) {
    GooseRowItem *self = GOOSE_ROW_ITEM(obj);
    g_free(self->title);
    g_free(self->subtitle);
    G_OBJECT_CLASS(goose_row_item_parent_class)->finalize(obj);
}

static void goose_row_item_class_init(GooseRowItemClass *klass) {
    G_OBJECT_CLASS(klass)->finalize = goose_row_item_finalize;
}

static void goose_row_item_init(GooseRowItem *self) {
    self->row_id = 0;
    self->title = NULL;
    self->subtitle = NULL;
}

static GooseRowItem *goose_row_item_new(int64_t row_id, const char *title, const char *subtitle) {
    GooseRowItem *item = g_object_new(GOOSE_TYPE_ROW_ITEM, NULL);
    item->row_id = row_id;
    item->title = g_strdup(title ? title : "");
    item->subtitle = g_strdup(subtitle ? subtitle : "");
    return item;
}

/* ==================== Core Lifecycle & Polling ==================== */

bool gs_gtk4_init(void) {
    /* GTK4 is process-global and one-way; reject overlapping or repeated init(). */
    if (g_state != GS_STATE_UNINIT) {
        return false;
    }
    if (!gtk_init_check()) {
        return false;
    }
    g_state = GS_STATE_ACTIVE;
    g_cancel = g_cancellable_new();
    g_timers = g_hash_table_new(g_direct_hash, g_direct_equal);
    g_handle_quark = g_quark_from_static_string("goose-gtk4-handle");
    g_action_group_quark = g_quark_from_static_string("goose-gtk4-action-group");
    g_wake_token.ctx = g_main_context_ref(g_main_context_default());
    g_atomic_int_set(&g_wake_token.pending, 0);
    g_atomic_int_set(&g_wake_token.alive, 1);
    g_open_windows = 0;
    g_quit_requested = 0;
    return true;
}

void gs_gtk4_set_app_id(gs_gtk4_bytes app_id, gs_gtk4_bytes app_name) {
    char *cid = gs_gtk4_dup_cstr(app_id);
    if (cid) {
        if (cid[0] != '\0') g_set_prgname(cid);
        free(cid);
    }
    char *cname = gs_gtk4_dup_cstr(app_name);
    if (cname) {
        if (cname[0] != '\0') g_set_application_name(cname);
        free(cname);
    }
}

void gs_gtk4_shutdown(void) {
    if (g_state != GS_STATE_ACTIVE) return;
    g_state = GS_STATE_SHUTDOWN;
    g_atomic_int_set(&g_wake_token.alive, 0);

    if (g_cancel) {
        g_cancellable_cancel(g_cancel);
        g_clear_object(&g_cancel);
    }

    if (g_timers) {
        GHashTableIter iter;
        gpointer key;
        g_hash_table_iter_init(&iter, g_timers);
        while (g_hash_table_iter_next(&iter, &key, NULL)) {
            g_source_remove(GPOINTER_TO_UINT(key));
        }
        g_clear_pointer(&g_timers, g_hash_table_destroy);
    }

    /* Destroy every live GTK toplevel (including unretrieved builder windows). */
    GListModel *toplevels = gtk_window_get_toplevels();
    guint n_top = g_list_model_get_n_items(toplevels);
    GPtrArray *wins = g_ptr_array_new_with_free_func(g_object_unref);
    for (guint i = 0; i < n_top; i++) {
        GObject *item = g_list_model_get_item(toplevels, i);
        if (item) g_ptr_array_add(wins, item);
    }
    for (guint i = 0; i < wins->len; i++) {
        gtk_window_destroy(GTK_WINDOW(g_ptr_array_index(wins, i)));
    }
    g_ptr_array_unref(wins);

    /* Release all remaining registered objects (CSS providers detach from display). */
    if (g_slots) {
        for (uint32_t i = 1; i < g_slot_cap; i++) {
            if (g_slots[i].alive) {
                gs_gtk4_release_slot(encode_handle(i, g_slots[i].gen));
            }
        }
    }

    GMainContext *ctx = g_main_context_default();
    for (int i = 0; i < GS_GTK4_POLL_DRAIN_BUDGET; i++) {
        if (!g_main_context_iteration(ctx, FALSE)) break;
    }

    events_clear();
    g_free(g_slots);
    g_slots = NULL;
    g_slot_cap = 0;
    g_free_head = 0;
    g_open_windows = 0;
    g_quit_requested = 1;
}

void gs_gtk4_quit(void) {
    g_quit_requested = 1;
    g_main_context_wakeup(NULL);
}

uint64_t gs_gtk4_wake_token_get(void) {
    if (g_state != GS_STATE_ACTIVE) return 0;
    return (uint64_t)(uintptr_t)&g_wake_token;
}

static bool has_pending_output(void) {
    return (g_events.length > 0 || g_quit_requested || g_atomic_int_get(&g_wake_token.pending) != 0);
}

static int32_t try_dequeue_result(gs_gtk4_event *out) {
    if (event_pop(out)) return GS_GTK4_POLL_EVENT;
    if (g_atomic_int_compare_and_exchange(&g_wake_token.pending, 1, 0)) return GS_GTK4_POLL_WAKE;
    if (g_quit_requested) return GS_GTK4_POLL_QUIT;
    return -1;
}

int32_t gs_gtk4_poll_event(gs_gtk4_event *out, int32_t timeout_ms) {
    if (!out) return GS_GTK4_POLL_QUIT;

    int32_t rc = try_dequeue_result(out);
    if (rc >= 0) return rc;

    gint64 deadline_us = (timeout_ms > 0) ? (g_get_monotonic_time() + (gint64)timeout_ms * 1000) : 0;
    GMainContext *ctx = g_main_context_default();
    for (int budget = 0; budget < GS_GTK4_POLL_DRAIN_BUDGET; budget++) {
        if (has_pending_output()) break;
        if (timeout_ms > 0 && g_get_monotonic_time() >= deadline_us) break;
        if (!g_main_context_iteration(ctx, FALSE)) break;
    }

    rc = try_dequeue_result(out);
    if (rc >= 0) return rc;
    if (timeout_ms == 0) return GS_GTK4_POLL_IDLE;

    if (timeout_ms < 0) {
        while (!has_pending_output()) {
            g_main_context_iteration(ctx, TRUE);
        }
    } else {
        gint64 rem_us = deadline_us - g_get_monotonic_time();
        if (rem_us <= 0) return GS_GTK4_POLL_IDLE;
        guint rem_ms = (guint)((rem_us + 999) / 1000);
        int timed_out = 0;
        guint src_id = g_timeout_add(rem_ms, on_poll_timeout, &timed_out);
        while (!has_pending_output() && !timed_out) {
            g_main_context_iteration(ctx, TRUE);
        }
        if (!timed_out) {
            g_source_remove(src_id);
        }
    }

    rc = try_dequeue_result(out);
    if (rc >= 0) return rc;
    return GS_GTK4_POLL_IDLE;
}

void gs_gtk4_event_str(gs_rref out) {
    gs_gtk4_append_cstr(out, g_last.str);
}

void gs_gtk4_event_bytes(gs_rref out) {
    if (!g_last.bytes) return;
    gsize n = 0;
    const void *data = g_bytes_get_data(g_last.bytes, &n);
    if (n && n <= G_MAXINT64) gs_bld_append(out, data, (int64_t)n);
}

uint32_t gs_gtk4_event_path_count(void) {
    return g_last.paths ? g_last.paths->len : 0;
}

void gs_gtk4_event_path(uint32_t i, gs_rref out) {
    if (i < gs_gtk4_event_path_count())
        gs_gtk4_append_cstr(out, g_ptr_array_index(g_last.paths, i));
}

void gs_gtk4_event_path_display(uint32_t i, gs_rref out) {
    if (i >= gs_gtk4_event_path_count()) return;
    g_autofree char *display = g_filename_display_name(g_ptr_array_index(g_last.paths, i));
    gs_gtk4_append_cstr(out, display);
}

void gs_gtk4_event_key(uint32_t *keyval, uint32_t *code, uint32_t *mods) {
    *keyval = g_last.keyval;
    *code = g_last.keycode;
    *mods = g_last.modifiers;
}

void gs_gtk4_event_pointer(double *x, double *y, uint32_t *button, uint32_t *target) {
    *x = g_last.x;
    *y = g_last.y;
    *button = g_last.button;
    *target = g_last.target;
}

/* ==================== Window Close Intercept & Actions ==================== */

void gs_gtk4_window_set_confirm_close(uint32_t win_id, bool confirm, int32_t tag) {
    GObject *obj = gs_gtk4_resolve_obj(win_id);
    if (!obj || !GTK_IS_WINDOW(obj)) return;
    uint32_t idx = handle_idx(win_id);
    g_slots[idx].confirm_close = confirm ? 1 : 0;
    g_slots[idx].close_tag = tag;
    if (!confirm) {
        g_slots[idx].close_pending = 0;
    }
}

void gs_gtk4_window_force_close(uint32_t win_id) {
    GObject *obj = gs_gtk4_resolve_obj(win_id);
    if (!obj || !GTK_IS_WINDOW(obj)) return;
    uint32_t idx = handle_idx(win_id);
    g_slots[idx].close_pending = 0;
    GtkWindow *win = GTK_WINDOW(obj);
    if (gtk_window_get_hide_on_close(win)) {
        gtk_widget_set_visible(GTK_WIDGET(win), FALSE);
        return;
    }
    g_object_ref(win);
    mark_window_closed(win_id, 0);
    gs_gtk4_release_slot(win_id);
    gtk_window_destroy(win);
    g_object_unref(win);
}

static void on_simple_action_activate(GSimpleAction *action, GVariant *param, gpointer user_data) {
    (void)param;
    gs_gtk4_cb_data *cb = (gs_gtk4_cb_data *)user_data;
    if (g_state != GS_STATE_ACTIVE) return;
    event_push(GS_GTK4_EVENT_ACTION, cb->handle, cb->tag, 0, 0.0, g_action_get_name(G_ACTION(action)), false);
}

void gs_gtk4_window_add_action(uint32_t win_id, gs_gtk4_bytes name, int32_t tag) {
    GObject *obj = gs_gtk4_resolve_obj(win_id);
    if (!obj || !GTK_IS_WINDOW(obj)) return;
    char *cname = gs_gtk4_dup_cstr(name);
    if (!cname || cname[0] == '\0') {
        free(cname);
        return;
    }
    GSimpleActionGroup *group = (GSimpleActionGroup *)g_object_get_qdata(obj, g_action_group_quark);
    if (!group) {
        group = g_simple_action_group_new();
        gtk_widget_insert_action_group(GTK_WIDGET(obj), "win", G_ACTION_GROUP(group));
        g_object_set_qdata_full(obj, g_action_group_quark, group, g_object_unref);
    }
    GSimpleAction *action = g_simple_action_new(cname, NULL);
    g_signal_connect_data(
        action,
        "activate",
        G_CALLBACK(on_simple_action_activate),
        make_cb_data(win_id, tag),
        free_cb_data,
        0
    );
    g_action_map_add_action(G_ACTION_MAP(group), G_ACTION(action));
    g_object_unref(action);
    free(cname);
}

/* ==================== Async Dialogs ==================== */

static void on_alert_choose_done(GObject *source, GAsyncResult *res, gpointer user_data) {
    gs_gtk4_cb_data *cb = (gs_gtk4_cb_data *)user_data;
    GError *err = NULL;
    int choice = gtk_alert_dialog_choose_finish(GTK_ALERT_DIALOG(source), res, &err);
    if (err) {
        g_error_free(err);
        choice = -1;
    }
    if (g_state == GS_STATE_ACTIVE) {
        event_push(GS_GTK4_EVENT_DIALOG_RESULT, cb->handle, cb->tag, (int32_t)choice, 0.0, NULL, false);
    }
    g_free(cb);
}

void gs_gtk4_alert_choose(
    uint32_t win_id,
    gs_gtk4_bytes message,
    gs_gtk4_bytes detail,
    gs_gtk4_bytes buttons_nl,
    int32_t default_btn,
    int32_t cancel_btn,
    int32_t tag
) {
    if (g_state != GS_STATE_ACTIVE) return;
    GObject *obj = gs_gtk4_resolve_obj(win_id);
    GtkWindow *parent = (obj && GTK_IS_WINDOW(obj)) ? GTK_WINDOW(obj) : NULL;

    char *cmsg = gs_gtk4_dup_cstr(message);
    char *cdet = gs_gtk4_dup_cstr(detail);
    size_t btn_count = 0;
    char **btns = split_lines_dup(buttons_nl, &btn_count);

    GtkAlertDialog *dlg = gtk_alert_dialog_new("%s", cmsg ? cmsg : "");
    if (cdet && cdet[0] != '\0') gtk_alert_dialog_set_detail(dlg, cdet);
    if (btns && btn_count > 0) {
        gtk_alert_dialog_set_buttons(dlg, (const char *const *)btns);
        if (default_btn >= 0 && (size_t)default_btn < btn_count) gtk_alert_dialog_set_default_button(dlg, default_btn);
        if (cancel_btn >= 0 && (size_t)cancel_btn < btn_count) gtk_alert_dialog_set_cancel_button(dlg, cancel_btn);
    }
    gtk_alert_dialog_set_modal(dlg, TRUE);

    gtk_alert_dialog_choose(dlg, parent, g_cancel, on_alert_choose_done, make_cb_data(win_id, tag));
    g_object_unref(dlg);
    if (btns) g_strfreev(btns);
    free(cmsg);
    free(cdet);
}

/* ==================== Timers ==================== */

static gboolean on_user_timer(gpointer user_data) {
    if (g_state != GS_STATE_ACTIVE || !g_timers) return G_SOURCE_REMOVE;
    guint source_id = g_source_get_id(g_main_current_source());
    if (!g_hash_table_contains(g_timers, GUINT_TO_POINTER(source_id))) {
        return G_SOURCE_REMOVE;
    }
    int32_t tag = GPOINTER_TO_INT(user_data);
    event_push(GS_GTK4_EVENT_TIMER, source_id, tag, 0, 0.0, NULL, true);
    return G_SOURCE_CONTINUE;
}

uint32_t gs_gtk4_timer_start(uint32_t interval_ms, int32_t tag) {
    if (g_state != GS_STATE_ACTIVE || !g_timers) return 0;
    if (interval_ms == 0) interval_ms = 1;
    guint source_id = g_timeout_add(interval_ms, on_user_timer, GINT_TO_POINTER(tag));
    if (source_id != 0) {
        g_hash_table_insert(g_timers, GUINT_TO_POINTER(source_id), GINT_TO_POINTER(tag));
    }
    return source_id;
}

void gs_gtk4_timer_stop(uint32_t timer_id) {
    if (timer_id == 0 || !g_timers) return;
    if (g_hash_table_remove(g_timers, GUINT_TO_POINTER(timer_id))) {
        g_source_remove(timer_id);
    }
}

/* ==================== CSS & Builder ==================== */

uint32_t gs_gtk4_load_css(gs_gtk4_bytes css) {
    GdkDisplay *display = gdk_display_get_default();
    if (!display || g_state != GS_STATE_ACTIVE) return 0;
    GtkCssProvider *provider = gtk_css_provider_new();
    if (css.len > 0 && css.data) {
        char *text = gs_gtk4_dup_cstr(css);
        if (text) {
            gtk_css_provider_load_from_string(provider, text);
            free(text);
        }
    }
    gtk_style_context_add_provider_for_display(
        display,
        GTK_STYLE_PROVIDER(provider),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION
    );
    uint32_t h = gs_gtk4_register_obj(G_OBJECT(provider), false);
    if (h == 0) {
        gtk_style_context_remove_provider_for_display(display, GTK_STYLE_PROVIDER(provider));
    }
    g_object_unref(provider);
    return h;
}

void gs_gtk4_css_update(uint32_t provider_id, gs_gtk4_bytes css) {
    GObject *obj = gs_gtk4_resolve_obj(provider_id);
    if (!obj || !GTK_IS_CSS_PROVIDER(obj)) return;
    char *text = gs_gtk4_dup_cstr(css);
    if (!text) return;
    gtk_css_provider_load_from_string(GTK_CSS_PROVIDER(obj), text);
    free(text);
}

uint32_t gs_gtk4_builder_new(void) {
    if (g_state != GS_STATE_ACTIVE) return 0;
    GtkBuilder *builder = gtk_builder_new();
    GooseBuilderScope *scope = goose_builder_scope_new();
    gtk_builder_set_scope(builder, GTK_BUILDER_SCOPE(scope));
    g_object_unref(scope);
    uint32_t h = gs_gtk4_register_obj(G_OBJECT(builder), false);
    g_object_unref(builder);
    return h;
}

void gs_gtk4_builder_bind_signal(uint32_t builder_id, gs_gtk4_bytes name, int32_t tag) {
    GObject *bobj = gs_gtk4_resolve_obj(builder_id);
    if (!bobj || !GTK_IS_BUILDER(bobj)) return;
    GtkBuilderScope *scope = gtk_builder_get_scope(GTK_BUILDER(bobj));
    if (!scope || !GOOSE_IS_BUILDER_SCOPE(scope)) return;
    char *cname = gs_gtk4_dup_cstr(name);
    if (!cname) return;
    g_hash_table_replace(GOOSE_BUILDER_SCOPE(scope)->bindings, g_strdup(cname), GINT_TO_POINTER(tag));
    free(cname);
}

bool gs_gtk4_builder_load_string(uint32_t builder_id, gs_gtk4_bytes xml) {
    GObject *bobj = gs_gtk4_resolve_obj(builder_id);
    if (!bobj || !GTK_IS_BUILDER(bobj)) return false;
    char *text = gs_gtk4_dup_cstr(xml);
    if (!text) return false;
    GError *err = NULL;
    gboolean ok = gtk_builder_add_from_string(GTK_BUILDER(bobj), text, (gssize)xml.len, &err);
    free(text);
    if (!ok) {
        if (err) {
            g_printerr("gtk4: builder error: %s\n", err->message);
            g_error_free(err);
        }
        return false;
    }
    return true;
}

uint32_t gs_gtk4_builder_object(uint32_t builder_id, gs_gtk4_bytes name) {
    GObject *bobj = gs_gtk4_resolve_obj(builder_id);
    if (!bobj || !GTK_IS_BUILDER(bobj)) return 0;
    char *cname = gs_gtk4_dup_cstr(name);
    if (!cname) return 0;
    GObject *obj = gtk_builder_get_object(GTK_BUILDER(bobj), cname);
    free(cname);
    if (!obj) return 0;
    return gs_gtk4_register_obj(obj, GTK_IS_WINDOW(obj));
}

void gs_gtk4_builder_release(uint32_t builder_id) {
    gs_gtk4_release_slot(builder_id);
}

/* ==================== Virtualized GtkListView / GListStore ==================== */

uint32_t gs_gtk4_liststore_new(void) {
    if (g_state != GS_STATE_ACTIVE) return 0;
    GListStore *store = g_list_store_new(GOOSE_TYPE_ROW_ITEM);
    uint32_t h = gs_gtk4_register_obj(G_OBJECT(store), false);
    g_object_unref(store);
    return h;
}

void gs_gtk4_liststore_release(uint32_t store_id) {
    gs_gtk4_release_slot(store_id);
}

void gs_gtk4_liststore_append(
    uint32_t store_id,
    int64_t row_id,
    gs_gtk4_bytes title,
    gs_gtk4_bytes subtitle
) {
    GObject *obj = gs_gtk4_resolve_obj(store_id);
    if (!obj || !G_IS_LIST_STORE(obj)) return;
    char *ct = gs_gtk4_dup_cstr(title);
    char *cs = gs_gtk4_dup_cstr(subtitle);
    GooseRowItem *item = goose_row_item_new(row_id, ct, cs);
    g_list_store_append(G_LIST_STORE(obj), item);
    g_object_unref(item);
    free(ct);
    free(cs);
}

void gs_gtk4_liststore_clear(uint32_t store_id) {
    GObject *obj = gs_gtk4_resolve_obj(store_id);
    if (!obj || !G_IS_LIST_STORE(obj)) return;
    g_list_store_remove_all(G_LIST_STORE(obj));
}

void gs_gtk4_liststore_remove(uint32_t store_id, uint32_t index) {
    GObject *obj = gs_gtk4_resolve_obj(store_id);
    if (!obj || !G_IS_LIST_STORE(obj)) return;
    if (index < g_list_model_get_n_items(G_LIST_MODEL(obj))) {
        g_list_store_remove(G_LIST_STORE(obj), index);
    }
}

uint32_t gs_gtk4_liststore_len(uint32_t store_id) {
    GObject *obj = gs_gtk4_resolve_obj(store_id);
    if (!obj || !G_IS_LIST_STORE(obj)) return 0;
    return (uint32_t)g_list_model_get_n_items(G_LIST_MODEL(obj));
}

int64_t gs_gtk4_liststore_get_row_id(uint32_t store_id, uint32_t index) {
    GObject *obj = gs_gtk4_resolve_obj(store_id);
    if (!obj || !G_IS_LIST_STORE(obj)) return 0;
    GObject *item = g_list_model_get_item(G_LIST_MODEL(obj), index);
    if (!item) return 0;
    int64_t rid = GOOSE_IS_ROW_ITEM(item) ? GOOSE_ROW_ITEM(item)->row_id : 0;
    g_object_unref(item);
    return rid;
}

void gs_gtk4_liststore_get_title(uint32_t store_id, uint32_t index, gs_rref out) {
    GObject *obj = gs_gtk4_resolve_obj(store_id);
    if (!obj || !G_IS_LIST_STORE(obj)) return;
    GObject *item = g_list_model_get_item(G_LIST_MODEL(obj), index);
    if (!item) return;
    if (GOOSE_IS_ROW_ITEM(item)) {
        gs_gtk4_append_cstr(out, GOOSE_ROW_ITEM(item)->title);
    }
    g_object_unref(item);
}

static void on_list_item_setup(GtkSignalListItemFactory *factory, GtkListItem *item, gpointer user_data) {
    (void)factory;
    (void)user_data;
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
    gtk_widget_set_margin_start(box, 10);
    gtk_widget_set_margin_end(box, 10);
    gtk_widget_set_margin_top(box, 4);
    gtk_widget_set_margin_bottom(box, 4);

    GtkWidget *title = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(title), 0.0f);
    gtk_widget_set_hexpand(title, TRUE);

    GtkWidget *sub = gtk_label_new("");
    gtk_label_set_xalign(GTK_LABEL(sub), 1.0f);
    gtk_widget_add_css_class(sub, "dim-label");

    gtk_box_append(GTK_BOX(box), title);
    gtk_box_append(GTK_BOX(box), sub);
    gtk_list_item_set_child(item, box);
}

static void on_list_item_bind(GtkSignalListItemFactory *factory, GtkListItem *item, gpointer user_data) {
    (void)factory;
    (void)user_data;
    GtkWidget *box = gtk_list_item_get_child(item);
    GObject *obj = gtk_list_item_get_item(item);
    if (!box || !obj || !GOOSE_IS_ROW_ITEM(obj)) return;
    GooseRowItem *ri = GOOSE_ROW_ITEM(obj);
    GtkWidget *title = gtk_widget_get_first_child(box);
    GtkWidget *sub = title ? gtk_widget_get_next_sibling(title) : NULL;
    if (title && GTK_IS_LABEL(title)) gtk_label_set_text(GTK_LABEL(title), ri->title ? ri->title : "");
    if (sub && GTK_IS_LABEL(sub)) gtk_label_set_text(GTK_LABEL(sub), ri->subtitle ? ri->subtitle : "");
}

void gs_gtk4_listview_bind_store(uint32_t listview_id, uint32_t store_id) {
    GObject *lv_obj = gs_gtk4_resolve_obj(listview_id);
    GObject *st_obj = gs_gtk4_resolve_obj(store_id);
    if (!lv_obj || !GTK_IS_LIST_VIEW(lv_obj) || !st_obj || !G_IS_LIST_STORE(st_obj)) return;

    g_object_ref(st_obj);
    GtkSingleSelection *sel = gtk_single_selection_new(G_LIST_MODEL(st_obj));
    gtk_list_view_set_model(GTK_LIST_VIEW(lv_obj), GTK_SELECTION_MODEL(sel));
    g_object_unref(sel);

    GtkListItemFactory *factory = gtk_signal_list_item_factory_new();
    g_signal_connect(factory, "setup", G_CALLBACK(on_list_item_setup), NULL);
    g_signal_connect(factory, "bind", G_CALLBACK(on_list_item_bind), NULL);
    gtk_list_view_set_factory(GTK_LIST_VIEW(lv_obj), factory);
    g_object_unref(factory);
}

/* ==================== DropDown & Picture RGBA8 ==================== */

void gs_gtk4_dropdown_set_items_nl(uint32_t id, gs_gtk4_bytes items_nl) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_DROP_DOWN(obj)) return;
    size_t count = 0;
    char **items = split_lines_dup(items_nl, &count);
    GtkStringList *list = gtk_string_list_new((const char *const *)items);
    gtk_drop_down_set_model(GTK_DROP_DOWN(obj), G_LIST_MODEL(list));
    g_object_unref(list);
    if (items) g_strfreev(items);
}

void gs_gtk4_picture_set_rgba8(uint32_t id, int32_t width, int32_t height, gs_gtk4_bytes pixels) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_PICTURE(obj)) return;
    if (width <= 0 || height <= 0 || !pixels.data || pixels.len <= 0) return;
    uint64_t w = (uint64_t)(uint32_t)width;
    uint64_t h = (uint64_t)(uint32_t)height;
    uint64_t row_bytes = w * 4u;
    if (row_bytes > (uint64_t)G_MAXSIZE || h > (uint64_t)G_MAXSIZE / row_bytes) return;
    uint64_t expected = row_bytes * h;
    if (expected > (uint64_t)pixels.len) return;
    GBytes *bytes = g_bytes_new(pixels.data, (gsize)expected);
    GdkTexture *tex = gdk_memory_texture_new(
        width,
        height,
        GDK_MEMORY_R8G8B8A8,
        bytes,
        (gsize)row_bytes
    );
    gtk_picture_set_paintable(GTK_PICTURE(obj), GDK_PAINTABLE(tex));
    g_object_unref(tex);
    g_bytes_unref(bytes);
}

/* ==================== TextView ==================== */

void gs_gtk4_textview_get_text(uint32_t id, gs_rref out) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    GtkTextIter start, end;
    gtk_text_buffer_get_bounds(buf, &start, &end);
    char *text = gtk_text_buffer_get_text(buf, &start, &end, FALSE);
    if (text) {
        gs_gtk4_append_cstr(out, text);
        g_free(text);
    }
}

bool gs_gtk4_textview_set_text(uint32_t id, gs_gtk4_bytes text) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return false;
    if (!gs_gtk4_valid_text(text) || text.len > (int64_t)G_MAXINT) return false;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    const char *src = (text.data && text.len > 0) ? (const char *)text.data : "";
    gint len = (text.data && text.len > 0) ? (gint)text.len : 0;
    gtk_text_buffer_set_text(buf, src, len);
    return true;
}

bool gs_gtk4_textview_insert_at_cursor(uint32_t id, gs_gtk4_bytes text) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return false;
    if (!gs_gtk4_valid_text(text) || text.len > (int64_t)G_MAXINT) return false;
    if (text.len == 0) return true;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    gtk_text_buffer_begin_user_action(buf);
    gtk_text_buffer_insert_at_cursor(buf, (const char *)text.data, (gint)text.len);
    gtk_text_buffer_end_user_action(buf);
    return true;
}

int32_t gs_gtk4_textview_line_count(uint32_t id) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return 0;
    return (int32_t)gtk_text_buffer_get_line_count(gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj)));
}

bool gs_gtk4_textview_get_modified(uint32_t id) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return false;
    return gtk_text_buffer_get_modified(gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj))) ? true : false;
}

void gs_gtk4_textview_set_modified(uint32_t id, bool modified) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return;
    gtk_text_buffer_set_modified(gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj)), modified ? TRUE : FALSE);
}

void gs_gtk4_textview_cursor_line_col(uint32_t id, int32_t *out_line, int32_t *out_col) {
    if (out_line) *out_line = 1;
    if (out_col) *out_col = 1;
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_mark(buf, &it, gtk_text_buffer_get_insert(buf));
    if (out_line) *out_line = (int32_t)gtk_text_iter_get_line(&it) + 1;
    if (out_col) *out_col = (int32_t)gtk_text_iter_get_line_offset(&it) + 1;
}

void gs_gtk4_textview_select_range(uint32_t id, int32_t start_char, int32_t end_char) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    int32_t total = (int32_t)gtk_text_buffer_get_char_count(buf);
    if (start_char < 0) start_char = 0;
    if (end_char < 0) end_char = 0;
    if (start_char > total) start_char = total;
    if (end_char > total) end_char = total;
    GtkTextIter s_it, e_it;
    gtk_text_buffer_get_iter_at_offset(buf, &s_it, start_char);
    gtk_text_buffer_get_iter_at_offset(buf, &e_it, end_char);
    gtk_text_buffer_select_range(buf, &s_it, &e_it);
    gtk_text_view_scroll_to_iter(GTK_TEXT_VIEW(obj), &s_it, 0.15, FALSE, 0.0, 0.0);
}

bool gs_gtk4_textview_replace_selection(uint32_t id, gs_gtk4_bytes replacement) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return false;
    if (!gs_gtk4_valid_text(replacement) || replacement.len > (int64_t)G_MAXINT) return false;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    GtkTextIter s_it, e_it;
    if (!gtk_text_buffer_get_selection_bounds(buf, &s_it, &e_it)) return false;
    gtk_text_buffer_begin_user_action(buf);
    gtk_text_buffer_delete(buf, &s_it, &e_it);
    if (replacement.len > 0) {
        gtk_text_buffer_insert(buf, &s_it, (const char *)replacement.data, (gint)replacement.len);
    }
    gtk_text_buffer_end_user_action(buf);
    return true;
}

bool gs_gtk4_textview_replace_all_text(uint32_t id, gs_gtk4_bytes text) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return false;
    if (!gs_gtk4_valid_text(text) || text.len > (int64_t)G_MAXINT) return false;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    GtkTextIter s_it, e_it;
    gtk_text_buffer_get_bounds(buf, &s_it, &e_it);
    gtk_text_buffer_begin_user_action(buf);
    gtk_text_buffer_delete(buf, &s_it, &e_it);
    if (text.len > 0) {
        gtk_text_buffer_insert(buf, &s_it, (const char *)text.data, (gint)text.len);
    }
    gtk_text_buffer_end_user_action(buf);
    return true;
}

void gs_gtk4_textview_set_wrap(uint32_t id, bool wrap) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return;
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(obj), wrap ? GTK_WRAP_WORD_CHAR : GTK_WRAP_NONE);
}

void gs_gtk4_textview_undo(uint32_t id) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    if (gtk_text_buffer_get_can_undo(buf)) gtk_text_buffer_undo(buf);
}

void gs_gtk4_textview_redo(uint32_t id) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!obj || !GTK_IS_TEXT_VIEW(obj)) return;
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj));
    if (gtk_text_buffer_get_can_redo(buf)) gtk_text_buffer_redo(buf);
}
