#include "gtk4_internal.h"

typedef enum {
    CLICKED = 1, ENTRY_CHANGED, ADJ_CHANGED, ADJ_VALUE, TEXT_CHANGED, CURSOR_CHANGED,
    LINK, POSITION, KEYS, PRESS, DROP, GENERIC
} Signal;

typedef struct {
    uint32_t keyval, required, forbidden, mapped, focused;
    int32_t tag;
    bool texture, consume, filter_ime, enabled;
} KeyRule;

typedef struct {
    uint32_t id, owner;
    int32_t tag;
    Signal signal;
    GWeakRef emitter;
    gulong handler;
    bool enabled, handled;
    uint32_t child;
    int32_t max_width;
    GArray *rules;
} Binding;

/* GTK may own the emitter longer than Goose owns its handle (or vice versa).
 * Index by both token and owner so a row rebuild only touches that row. */
static GHashTable *bindings, *by_owner;
static uint32_t last_id;

static Binding *binding(uint32_t id) {
    return bindings ? g_hash_table_lookup(bindings, GUINT_TO_POINTER(id)) : NULL;
}

static GSList *owner_bindings(uint32_t owner) {
    return by_owner ? g_hash_table_lookup(by_owner, GUINT_TO_POINTER(owner)) : NULL;
}

static void unindex_binding(uint32_t owner, Binding *b) {
    GSList *rest = g_slist_remove(owner_bindings(owner), b);
    if (rest) g_hash_table_insert(by_owner, GUINT_TO_POINTER(owner), rest);
    else g_hash_table_remove(by_owner, GUINT_TO_POINTER(owner));
}

void gs_gtk4_disconnect(uint32_t id) {
    Binding *b = binding(id);
    if (!b) return;
    g_hash_table_remove(bindings, GUINT_TO_POINTER(id));
    unindex_binding(b->owner, b);
    if (b->child) unindex_binding(b->child, b);
    if (!g_hash_table_size(bindings)) {
        g_clear_pointer(&bindings, g_hash_table_unref);
        g_clear_pointer(&by_owner, g_hash_table_unref);
    }
    g_autoptr(GObject) emitter = g_weak_ref_get(&b->emitter);
    g_weak_ref_clear(&b->emitter);
    if (emitter) {
        if (g_signal_handler_is_connected(emitter, b->handler))
            g_signal_handler_disconnect(emitter, b->handler);
        if (b->signal == POSITION && gs_gtk4_active())
            gtk_widget_queue_allocate(GTK_WIDGET(emitter));
        if (GTK_IS_EVENT_CONTROLLER(emitter)) {
            GtkEventController *c = GTK_EVENT_CONTROLLER(emitter);
            GtkWidget *w = gtk_event_controller_get_widget(c);
            if (w) gtk_widget_remove_controller(w, c);
        }
    }
    g_clear_pointer(&b->rules, g_array_unref);
    g_free(b);
}

void gs_gtk4_disconnect_owner(uint32_t owner) {
    GSList *list;
    while ((list = owner_bindings(owner))) {
        Binding *b = list->data;
        gs_gtk4_disconnect(b->id);
    }
}

static Binding *new_binding(uint32_t owner, int32_t tag, Signal signal, GObject *emitter) {
    if (!bindings) {
        bindings = g_hash_table_new(g_direct_hash, g_direct_equal);
        by_owner = g_hash_table_new(g_direct_hash, g_direct_equal);
    }
    Binding *b = g_new0(Binding, 1);
    do { b->id = ++last_id; } while (!b->id || binding(b->id));
    b->owner = owner;
    b->tag = tag;
    b->signal = signal;
    b->enabled = true;
    g_weak_ref_init(&b->emitter, emitter);
    g_hash_table_insert(bindings, GUINT_TO_POINTER(b->id), b);
    g_hash_table_insert(by_owner, GUINT_TO_POINTER(owner), g_slist_prepend(owner_bindings(owner), b));
    return b;
}

static Binding *connect_signal(uint32_t owner, int32_t tag, Signal signal, GObject *emitter,
                               const char *name, GCallback callback) {
    Binding *b = new_binding(owner, tag, signal, emitter);
    b->handler = g_signal_connect(emitter, name, callback, b);
    return b;
}

uint32_t gs_gtk4_on_signal(uint32_t owner, gs_gtk4_bytes name, int32_t tag) {
    GObject *obj = gs_gtk4_resolve_obj(owner);
    if (!gs_gtk4_active() || !GTK_IS_WIDGET(obj) || !name.len || !gs_gtk4_valid_text(name)) return 0;
    g_autofree char *s = g_strndup((const char *)name.data, name.len);
    guint id;
    GQuark detail;
    if (!g_signal_parse_name(s, G_OBJECT_TYPE(obj), &id, &detail, TRUE)) return 0;
    GSignalQuery query;
    g_signal_query(id, &query);
    if (query.return_type != G_TYPE_NONE) return 0;
    if (detail && !strcmp(query.signal_name, "notify")) {
        const char *prop = g_quark_to_string(detail);
        GParamSpec *spec = g_object_class_find_property(G_OBJECT_GET_CLASS(obj), prop);
        if (!spec || strcmp(prop, spec->name)) return 0;
    }
    Binding *b = new_binding(owner, tag, GENERIC, obj);
    b->handler = g_signal_connect_closure_by_id(obj, id, detail, gs_gtk4_signal_closure(owner, tag), FALSE);
    return b->id;
}

static void replace_policy(uint32_t owner, Signal signal, uint32_t child) {
    for (GSList *l = owner_bindings(owner); l; l = l->next) {
        Binding *b = l->data;
        if (b->signal == signal && b->child == child) {
            gs_gtk4_disconnect(b->id);
            return;
        }
    }
}

static bool live(Binding *b) {
    return b->enabled && gs_gtk4_active() && gs_gtk4_resolve_obj(b->owner);
}

static gs_gtk4_qitem notification(Binding *b, int kind) {
    return (gs_gtk4_qitem){.ev = {kind, b->owner, b->tag, 0, 0}, .require_live_source = true};
}

static void changed(GObject *emitter, Binding *b) {
    if (!live(b)) return;
    gs_gtk4_qitem item = notification(b, GS_GTK4_EVENT_SIGNAL);
    if (b->signal != CLICKED) item.notification = b->signal;
    if (GTK_IS_ADJUSTMENT(emitter)) item.ev.f64_val = gtk_adjustment_get_value(GTK_ADJUSTMENT(emitter));
    gs_gtk4_enqueue(item);
}

static void cursor_changed(GObject *emitter, GParamSpec *spec, Binding *b) {
    (void)spec;
    changed(emitter, b);
}

uint32_t gs_gtk4_connect(uint32_t owner, int32_t signal, int32_t tag) {
    GObject *obj = gs_gtk4_resolve_obj(owner);
    if (!gs_gtk4_active() || !obj) return 0;
    const char *name;
    GCallback cb = G_CALLBACK(changed);
    switch (signal) {
    case CLICKED:
        if (!GTK_IS_BUTTON(obj)) return 0;
        name = "clicked";
        break;
    case ENTRY_CHANGED:
        if (!GTK_IS_ENTRY(obj)) return 0;
        name = "changed";
        break;
    case ADJ_CHANGED:
    case ADJ_VALUE:
        if (!GTK_IS_ADJUSTMENT(obj)) return 0;
        name = signal == ADJ_CHANGED ? "changed" : "value-changed";
        break;
    case TEXT_CHANGED:
    case CURSOR_CHANGED:
        if (!GTK_IS_TEXT_VIEW(obj)) return 0;
        replace_policy(owner, signal, 0);
        obj = G_OBJECT(gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj)));
        name = signal == TEXT_CHANGED ? "changed" : "notify::cursor-position";
        if (signal == CURSOR_CHANGED) cb = G_CALLBACK(cursor_changed);
        break;
    default: return 0;
    }
    return connect_signal(owner, tag, signal, obj, name, cb)->id;
}

static gboolean activate_link(GtkLabel *label, const char *uri, Binding *b) {
    (void)label;
    if (!live(b)) return FALSE;
    gs_gtk4_qitem item = notification(b, GS_GTK4_EVENT_SIGNAL);
    item.str = g_strdup(uri);
    gs_gtk4_enqueue(item);
    return b->handled;
}

uint32_t gs_gtk4_activate_link(uint32_t owner, bool handled, int32_t tag) {
    GObject *obj = gs_gtk4_resolve_obj(owner);
    if (!GTK_IS_LABEL(obj)) return 0;
    replace_policy(owner, LINK, 0);
    Binding *b = connect_signal(owner, tag, LINK, obj, "activate-link", G_CALLBACK(activate_link));
    b->handled = handled;
    return b->id;
}

static gboolean position_child(GtkOverlay *host, GtkWidget *child, GdkRectangle *rect, Binding *b) {
    if (!live(b) || gs_gtk4_resolve_obj(b->child) != G_OBJECT(child)) return FALSE;
    int width = gtk_widget_get_width(GTK_WIDGET(host));
    rect->width = MIN(width, b->max_width);
    rect->x = (width - rect->width) / 2;
    rect->y = 0;
    rect->height = gtk_widget_get_height(GTK_WIDGET(host));
    return TRUE;
}

uint32_t gs_gtk4_center_overlay(uint32_t owner, uint32_t child, int32_t max_width) {
    GObject *host = gs_gtk4_resolve_obj(owner);
    GObject *obj = gs_gtk4_resolve_obj(child);
    if (!GTK_IS_OVERLAY(host) || !GTK_IS_WIDGET(obj) || max_width <= 0 ||
        gtk_widget_get_parent(GTK_WIDGET(obj)) != GTK_WIDGET(host)) return 0;
    replace_policy(owner, POSITION, child);
    Binding *b = connect_signal(owner, 0, POSITION, host, "get-child-position", G_CALLBACK(position_child));
    b->child = child;
    g_hash_table_insert(by_owner, GUINT_TO_POINTER(child), g_slist_prepend(owner_bindings(child), b));
    b->max_width = max_width;
    gtk_widget_queue_allocate(GTK_WIDGET(host));
    return b->id;
}

static gboolean key_pressed(GtkEventControllerKey *controller, guint keyval, guint code,
                            GdkModifierType mods, Binding *b) {
    if (!live(b)) return FALSE;
    for (guint i = 0; i < b->rules->len; i++) {
        KeyRule *r = &g_array_index(b->rules, KeyRule, i);
        if (!r->enabled || r->keyval != gdk_keyval_to_lower(keyval) ||
            (mods & r->required) != r->required || (mods & r->forbidden)) continue;
        if (r->mapped) {
            GObject *w = gs_gtk4_resolve_obj(r->mapped);
            if (!GTK_IS_WIDGET(w) || !gtk_widget_get_mapped(GTK_WIDGET(w))) continue;
        }
        if (r->focused) {
            GObject *w = gs_gtk4_resolve_obj(r->focused);
            if (!GTK_IS_WIDGET(w) || !gtk_widget_has_focus(GTK_WIDGET(w))) continue;
        }
        if (r->texture) {
            GtkWidget *w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(controller));
            GdkContentFormats *formats = gdk_clipboard_get_formats(gtk_widget_get_clipboard(w));
            if (!gdk_content_formats_contain_gtype(formats, GDK_TYPE_TEXTURE)) continue;
        }
        /* Observed keys reach GTK normally. For intercepted keys let the
         * focused editor finish composition before dispatching a shortcut. */
        if (r->filter_ime && r->consume) {
            GtkEventController *c = GTK_EVENT_CONTROLLER(controller);
            GdkEvent *event = gtk_event_controller_get_current_event(c);
            GtkRoot *root = gtk_widget_get_root(gtk_event_controller_get_widget(c));
            GtkWidget *focus = root ? gtk_root_get_focus(root) : NULL;
            if (event && GTK_IS_TEXT_VIEW(focus) &&
                gtk_text_view_im_context_filter_keypress(GTK_TEXT_VIEW(focus), event))
                return TRUE;
        }
        gs_gtk4_qitem item = notification(b, GS_GTK4_EVENT_KEY);
        item.ev.tag = r->tag;
        item.keyval = keyval;
        item.keycode = code;
        item.modifiers = mods;
        gs_gtk4_enqueue(item);
        return r->consume;
    }
    return FALSE;
}

static void pressed(GtkGestureClick *gesture, int count, double x, double y, Binding *b) {
    if (!live(b)) return;
    GtkWidget *w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture));
    gs_gtk4_qitem item = notification(b, GS_GTK4_EVENT_CLICK);
    item.ev.int_val = count;
    item.x = x;
    item.y = y;
    item.button = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
    item.target = gs_gtk4_borrow_widget(gtk_widget_pick(w, x, y, GTK_PICK_DEFAULT));
    gs_gtk4_enqueue(item);
}

static gboolean drop(GtkDropTarget *target, const GValue *value, double x, double y, Binding *b) {
    (void)target;
    if (!live(b) || !G_VALUE_HOLDS(value, GDK_TYPE_FILE_LIST)) return FALSE;
    GdkFileList *list = g_value_get_boxed(value);
    if (!list) return FALSE;
    g_autoptr(GSList) files = gdk_file_list_get_files(list);
    if (!files) return FALSE;
    g_autoptr(GPtrArray) paths = g_ptr_array_new_with_free_func(g_free);
    for (GSList *l = files; l; l = l->next)
        if (!gs_gtk4_add_path(paths, l->data)) return FALSE;
    gs_gtk4_qitem item = notification(b, GS_GTK4_EVENT_DROP);
    item.x = x;
    item.y = y;
    item.paths = g_steal_pointer(&paths);
    gs_gtk4_enqueue(item);
    return TRUE;
}

static bool valid_phase(int32_t phase) {
    return phase >= GTK_PHASE_NONE && phase <= GTK_PHASE_TARGET;
}

uint32_t gs_gtk4_controller(uint32_t owner, int32_t signal, int32_t phase, int32_t tag) {
    GObject *obj = gs_gtk4_resolve_obj(owner);
    if (!gs_gtk4_active() || !GTK_IS_WIDGET(obj) || !valid_phase(phase)) return 0;
    GtkEventController *c;
    Binding *b;
    switch (signal) {
    case KEYS:
        c = gtk_event_controller_key_new();
        b = connect_signal(owner, tag, KEYS, G_OBJECT(c), "key-pressed", G_CALLBACK(key_pressed));
        b->rules = g_array_new(FALSE, FALSE, sizeof(KeyRule));
        break;
    case PRESS:
        c = GTK_EVENT_CONTROLLER(gtk_gesture_click_new());
        gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(c), 0);
        b = connect_signal(owner, tag, PRESS, G_OBJECT(c), "pressed", G_CALLBACK(pressed));
        break;
    case DROP:
        c = GTK_EVENT_CONTROLLER(gtk_drop_target_new(GDK_TYPE_FILE_LIST, GDK_ACTION_COPY));
        b = connect_signal(owner, tag, DROP, G_OBJECT(c), "drop", G_CALLBACK(drop));
        break;
    default: return 0;
    }
    gtk_event_controller_set_propagation_phase(c, phase);
    gtk_widget_add_controller(GTK_WIDGET(obj), c);
    return b->id;
}

void gs_gtk4_set_phase(uint32_t id, int32_t phase) {
    Binding *b = binding(id);
    if (!b || !valid_phase(phase)) return;
    g_autoptr(GObject) obj = g_weak_ref_get(&b->emitter);
    if (GTK_IS_EVENT_CONTROLLER(obj))
        gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(obj), phase);
}

void gs_gtk4_set_enabled(uint32_t id, bool enabled) {
    Binding *b = binding(id);
    if (!b || b->enabled == enabled) return;
    if (b->signal == GENERIC) {
        g_autoptr(GObject) emitter = g_weak_ref_get(&b->emitter);
        if (!emitter) return;
        if (enabled) g_signal_handler_unblock(emitter, b->handler);
        else g_signal_handler_block(emitter, b->handler);
    }
    b->enabled = enabled;
    if (b->signal == POSITION) gtk_widget_queue_allocate(GTK_WIDGET(gs_gtk4_resolve_obj(b->owner)));
}

bool gs_gtk4_key_rule(uint32_t id, uint32_t keyval, uint32_t required, uint32_t forbidden,
                     uint32_t mapped, uint32_t focused, bool texture, bool consume, bool filter_ime,
                     int32_t tag) {
    Binding *b = binding(id);
    if (!b || !b->rules || !keyval || (required & forbidden)) return false;
    KeyRule r = {gdk_keyval_to_lower(keyval), required, forbidden, mapped, focused,
                 tag, texture, consume, filter_ime, true};
    g_array_append_val(b->rules, r);
    return true;
}

void gs_gtk4_key_enabled(uint32_t id, int32_t tag, bool enabled) {
    Binding *b = binding(id);
    if (!b || !b->rules) return;
    for (guint i = 0; i < b->rules->len; i++) {
        KeyRule *r = &g_array_index(b->rules, KeyRule, i);
        if (r->tag == tag) r->enabled = enabled;
    }
}

void gs_gtk4_clear_keys(uint32_t id) {
    Binding *b = binding(id);
    if (b && b->rules) g_array_set_size(b->rules, 0);
}
