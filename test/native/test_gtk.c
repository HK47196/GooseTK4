/* Include the shim to exercise internal queue and GTK callbacks without
 * exporting test-only symbols in the binding library. */
#include "../../src/gtk4_shim.c"
#include "../../src/gtk4_transfer.c"
#include "../../src/gtk4_runtime.c"
#include "../../src/gtk4_input.c"

static gs_gtk4_event expect(int kind, int tag) {
    gs_gtk4_event ev;
    g_assert_cmpint(gs_gtk4_poll_event(&ev, 2500), ==, GS_GTK4_POLL_EVENT);
    g_assert_cmpint(ev.kind, ==, kind);
    g_assert_cmpint(ev.tag, ==, tag);
    return ev;
}

static void queue_checks(void) {
    g_state = GS_STATE_ACTIVE;
    g_assert_cmpuint(sizeof(gs_gtk4_event), ==, 24);
    const guint8 bytes[] = {0, 'a', 0, 'b', 0};
    g_autoptr(GByteArray) out = g_byte_array_new();
    gs_gtk4_enqueue((gs_gtk4_qitem){.ev = {GS_GTK4_EVENT_CLIPBOARD, 0, 1, 1, 0},
                                    .bytes = g_bytes_new(bytes, sizeof bytes)});
    expect(GS_GTK4_EVENT_CLIPBOARD, 1);
    gs_gtk4_event ev;
    g_atomic_int_set(&g_wake_token.pending, 1);
    g_assert_cmpint(gs_gtk4_poll_event(&ev, 0), ==, GS_GTK4_POLL_WAKE);
    gs_gtk4_event_bytes(out);
    g_assert_cmpmem(out->data, out->len, bytes, sizeof bytes);
    event_push(GS_GTK4_EVENT_SIGNAL, 0, 2, 0, 0, "old", true);
    event_push(GS_GTK4_EVENT_SIGNAL, 0, 2, 0, 0, "new", true);
    expect(GS_GTK4_EVENT_SIGNAL, 2);
    g_assert_cmpstr(g_last.str, ==, "new");
    g_assert_null(g_last.bytes);
    g_assert_true(g_queue_is_empty(&g_events));

    g_autoptr(GListStore) files = g_list_store_new(G_TYPE_FILE);
    g_autoptr(GFile) first = g_file_new_for_path("/item\n1");
    g_autoptr(GFile) second = g_file_new_for_path("/item2");
    g_autoptr(GFile) remote = g_file_new_for_uri("example://host/remote");
    g_list_store_append(files, first);
    g_list_store_append(files, second);
    gs_gtk4_qitem item = result(&(Request){0, 3, OPEN_MULTIPLE});
    collect_selection(&item, G_LIST_MODEL(files), NULL, NULL);
    gs_gtk4_enqueue(item);
    expect(GS_GTK4_EVENT_DIALOG_RESULT, 3);
    g_assert_cmpuint(gs_gtk4_event_path_count(), ==, 2);
    g_byte_array_set_size(out, 0);
    gs_gtk4_event_path(0, out);
    gs_gtk4_event_path(2, out);
    g_assert_cmpmem(out->data, out->len, "/item\n1", 7);

    /* Display conversion must leave the native pathname usable for I/O. */
    const char native[] = "/item-\xff.txt";
    g_ptr_array_add(g_last.paths, g_strdup(native));
    g_byte_array_set_size(out, 0);
    gs_gtk4_event_path_display(2, out);
    g_assert_cmpuint(out->len, >, 0);
    g_assert_true(g_utf8_validate((const char *)out->data, out->len, NULL));
    g_byte_array_set_size(out, 0);
    gs_gtk4_event_path(2, out);
    g_assert_cmpmem(out->data, out->len, native, sizeof native - 1);

    /* Exercise both public parentless entry points without opening a chooser. */
    const gs_gtk4_bytes invalid = {(const uint8_t *)"a\0b", 3};
    gs_gtk4_file_open(0, invalid, 4);
    gs_gtk4_file_save(0, invalid, (gs_gtk4_bytes){0}, 5);
    for (int tag = 4; tag <= 5; tag++) {
        gs_gtk4_event dialog = expect(GS_GTK4_EVENT_DIALOG_RESULT, tag);
        g_assert_cmpuint(dialog.source, ==, 0);
        g_assert_cmpint(dialog.int_val, ==, -1);
    }
    gs_gtk4_file_open(123, invalid, 6);
    gs_gtk4_enqueue(result(&(Request){123, 7, OPEN}));
    g_assert_true(g_queue_is_empty(&g_events));

    g_list_store_append(files, remote);
    item = (gs_gtk4_qitem){0};
    collect_selection(&item, G_LIST_MODEL(files), NULL, NULL);
    g_assert_null(item.paths);
    g_assert_cmpint(item.ev.int_val, ==, -1);
    clear_payload(&item);
    g_autoptr(GError) err = g_error_new_literal(GTK_DIALOG_ERROR, GTK_DIALOG_ERROR_DISMISSED, "cancel");
    collect_selection(&item, NULL, NULL, err);
    g_assert_cmpint(item.ev.int_val, ==, 0);
    g_assert_null(item.str);
    collect_selection(&item, NULL, first, NULL);
    g_assert_cmpstr(item.str, ==, "/item\n1");
    gs_gtk4_enqueue(item);
    events_clear();
    g_assert_null(g_last.paths);
    g_assert_true(g_queue_is_empty(&g_events));
    g_print("QUEUE_OK\n");
}

static gboolean emit_key(GObject *keys, guint key, GdkModifierType mods) {
    gboolean handled = FALSE;
    g_signal_emit_by_name(keys, "key-pressed", key, 42u, mods, &handled);
    return handled;
}

static void keyboard_checks(uint32_t win, uint32_t prompt) {
    uint32_t id = gs_gtk4_controller(win, KEYS, GTK_PHASE_CAPTURE, 0);
    g_autoptr(GObject) keys = g_weak_ref_get(&binding(id)->emitter);
    g_assert_true(gs_gtk4_key_rule(id, GDK_KEY_Return, 0, GDK_SHIFT_MASK, prompt, 0, false, true, true, 10));
    g_assert_true(gs_gtk4_key_rule(id, GDK_KEY_Return, 0, 0, 0, 0, false, false, false, 11));
    g_assert_true(emit_key(keys, GDK_KEY_Return, 0));
    g_assert_false(emit_key(keys, GDK_KEY_Return, GDK_SHIFT_MASK));
    g_assert_false(emit_key(keys, GDK_KEY_Tab, 0));
    expect(GS_GTK4_EVENT_KEY, 10);
    expect(GS_GTK4_EVENT_KEY, 11);
    uint32_t key, code, mods;
    gs_gtk4_event_key(&key, &code, &mods);
    g_assert_cmpuint(key, ==, GDK_KEY_Return);
    g_assert_cmpuint(code, ==, 42);
    g_assert_cmpuint(mods, ==, GDK_SHIFT_MASK);
    gs_gtk4_key_enabled(id, 10, false);
    g_assert_false(emit_key(keys, GDK_KEY_Return, 0));
    expect(GS_GTK4_EVENT_KEY, 11);
    gs_gtk4_clear_keys(id);
    g_assert_false(emit_key(keys, GDK_KEY_Return, 0));

    g_assert_true(gs_gtk4_key_rule(id, GDK_KEY_v, GDK_CONTROL_MASK, 0, 0, prompt, true, true, false, 12));
    GdkClipboard *clip = clipboard(win);
    gdk_clipboard_set_text(clip, "plain");
    g_assert_false(emit_key(keys, GDK_KEY_v, GDK_CONTROL_MASK));
    g_autoptr(GBytes) rgba = g_bytes_new_static("\x01\x02\x03\xff", 4);
    g_autoptr(GdkTexture) texture = gdk_memory_texture_new(1, 1, GDK_MEMORY_R8G8B8A8, rgba, 4);
    gdk_clipboard_set_texture(clip, texture);
    g_assert_true(emit_key(keys, GDK_KEY_v, GDK_CONTROL_MASK));
    expect(GS_GTK4_EVENT_KEY, 12);
    gs_gtk4_clipboard_read(win, true, 13);
    gs_gtk4_clipboard_read(win, true, 14);
    g_autoptr(GByteArray) png = g_byte_array_new();
    int seen = 0;
    for (int i = 0; i < 2; i++) {
        gs_gtk4_event ev;
        g_assert_cmpint(gs_gtk4_poll_event(&ev, 2500), ==, GS_GTK4_POLL_EVENT);
        g_assert_cmpint(ev.kind, ==, GS_GTK4_EVENT_CLIPBOARD);
        g_assert_cmpint(ev.int_val, ==, 1);
        g_assert_true(ev.tag == 13 || ev.tag == 14);
        seen |= 1 << (ev.tag - 13);
        gs_gtk4_event_bytes(png);
        g_assert_cmpuint(png->len, >, 8);
        g_assert_cmpmem(png->data, 8, "\x89PNG\r\n\x1a\n", 8);
        g_assert_nonnull(memchr(png->data, 0, png->len));
        g_byte_array_set_size(png, 0);
    }
    g_assert_cmpint(seen, ==, 3);
    gs_gtk4_disconnect(id);
    g_assert_null(gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(keys)));
}

static void pointer_checks(uint32_t win) {
    uint32_t click = gs_gtk4_controller(win, PRESS, GTK_PHASE_CAPTURE, 20);
    g_autoptr(GObject) gesture = g_weak_ref_get(&binding(click)->emitter);
    g_signal_emit_by_name(gesture, "pressed", 2, 25.5, 40.0);
    g_assert_cmpint(expect(GS_GTK4_EVENT_CLICK, 20).int_val, ==, 2);
    g_assert_cmpfloat(g_last.x, ==, 25.5);
    g_assert_nonnull(gs_gtk4_resolve_obj(g_last.target));
    uint32_t id = gs_gtk4_controller(win, DROP, GTK_PHASE_BUBBLE, 21);
    g_autoptr(GObject) target = g_weak_ref_get(&binding(id)->emitter);
    gs_gtk4_set_phase(id, GTK_PHASE_CAPTURE);
    g_assert_cmpint(gtk_event_controller_get_propagation_phase(GTK_EVENT_CONTROLLER(target)), ==, GTK_PHASE_CAPTURE);
    g_autoptr(GFile) a = g_file_new_for_path("/first");
    g_autoptr(GFile) b = g_file_new_for_path("/second");
    GFile *files[] = {a, b};
    GValue val = G_VALUE_INIT;
    g_value_init(&val, GDK_TYPE_FILE_LIST);
    g_value_take_boxed(&val, gdk_file_list_new_from_array(files, 2));
    gboolean handled = FALSE;
    gs_gtk4_set_enabled(id, false);
    g_signal_emit_by_name(target, "drop", &val, 5.0, 10.0, &handled);
    g_assert_false(handled);
    gs_gtk4_set_enabled(id, true);
    g_signal_emit_by_name(target, "drop", &val, 5.0, 10.0, &handled);
    g_assert_true(handled);
    g_value_unset(&val);
    expect(GS_GTK4_EVENT_DROP, 21);
    g_assert_cmpuint(gs_gtk4_event_path_count(), ==, 2);
    g_assert_cmpstr(g_ptr_array_index(g_last.paths, 1), ==, "/second");
    g_assert_cmpfloat(g_last.y, ==, 10);
}

static void signal_checks(void) {
    g_autoptr(GObject) button = g_object_ref_sink(G_OBJECT(gtk_button_new()));
    uint32_t id = gs_gtk4_register_obj(button, false);
    gs_gtk4_connect(id, CLICKED, 30);
    g_signal_emit_by_name(button, "clicked");
    g_signal_emit_by_name(button, "clicked");
    expect(GS_GTK4_EVENT_SIGNAL, 30);
    gs_gtk4_release_slot(id);
    uint32_t fresh = gs_gtk4_register_obj(button, false);
    g_assert_cmpuint(id, !=, fresh);
    g_signal_emit_by_name(button, "clicked");
    gs_gtk4_event ev;
    g_assert_false(event_pop(&ev));
    for (int i = 0; i < 4096; i++) {
        gs_gtk4_release_slot(fresh);
        fresh = gs_gtk4_register_obj(button, false);
        g_assert_null(gs_gtk4_resolve_obj(id));
    }
    uint32_t link = gs_gtk4_label_new((gs_gtk4_bytes){0});
    gs_gtk4_activate_link(link, true, 31);
    gboolean handled = FALSE;
    g_signal_emit_by_name(gs_gtk4_resolve_obj(link), "activate-link", "test:uri", &handled);
    g_assert_true(handled);
    expect(GS_GTK4_EVENT_SIGNAL, 31);
    g_assert_cmpstr(g_last.str, ==, "test:uri");
    uint32_t observe = gs_gtk4_activate_link(link, false, 32);
    g_assert_false(activate_link(NULL, "test:uri", binding(observe)));
    expect(GS_GTK4_EVENT_SIGNAL, 32);
}

static void layout_checks(void) {
    uint32_t id = gs_gtk4_overlay_new();
    GtkWidget *host = GTK_WIDGET(gs_gtk4_resolve_obj(id));
    GtkWidget *child = gtk_label_new("centered");
    gtk_overlay_add_overlay(GTK_OVERLAY(host), child);
    uint32_t handle = gs_gtk4_borrow_widget(child);
    g_assert_true(gs_gtk4_center_overlay(id, handle, 1018) != 0);
    for (int width = 700; width <= 1300; width += 600) {
        gtk_widget_allocate(host, width, 400, -1, NULL);
        GdkRectangle rect = {0};
        gboolean handled = FALSE;
        g_signal_emit_by_name(host, "get-child-position", child, &rect, &handled);
        g_assert_true(handled);
        g_assert_cmpint(rect.width, ==, MIN(width, 1018));
        g_assert_cmpint(rect.x, ==, (width - rect.width) / 2);
        g_assert_cmpint(rect.height, ==, 400);
    }
    gtk_overlay_remove_overlay(GTK_OVERLAY(host), child);
    g_assert_null(gs_gtk4_resolve_obj(handle));
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "queue")) {
        queue_checks();
        return 0;
    }
    g_assert_true(gs_gtk4_init());
    uint32_t win = gs_gtk4_window_new();
    uint32_t prompt = gs_gtk4_text_view_new();
    GtkWindow *w = GTK_WINDOW(gs_gtk4_resolve_obj(win));
    GtkWidget *view = GTK_WIDGET(gs_gtk4_resolve_obj(prompt));
    gtk_window_set_default_size(w, 340, 200);
    gtk_window_set_child(w, view);
    gtk_window_present(w);
    gtk_widget_grab_focus(view);
    gs_gtk4_event ev;
    gs_gtk4_poll_event(&ev, 120);
    keyboard_checks(win, prompt);
    pointer_checks(win);
    signal_checks();
    layout_checks();
    gs_gtk4_clipboard_read(win, true, 55);
    gs_gtk4_shutdown();
    g_assert_null(bindings);
    g_assert_false(gs_gtk4_init());
    g_print("NATIVE_GTK_OK\n");
    return 0;
}
