#include "gtk4_internal.h"

typedef enum { OPEN, SAVE, OPEN_MULTIPLE, SELECT_FOLDER, READ_TEXT, READ_IMAGE } Operation;
typedef struct {
    uint32_t owner;
    int32_t tag;
    Operation op;
} Request;

static Request *request_new(uint32_t owner, int32_t tag, Operation op) {
    Request *r = g_new(Request, 1);
    *r = (Request){owner, tag, op};
    return r;
}

static gs_gtk4_qitem result(Request *r) {
    int kind = r->op >= READ_TEXT ? GS_GTK4_EVENT_CLIPBOARD : GS_GTK4_EVENT_DIALOG_RESULT;
    return (gs_gtk4_qitem){.ev = {kind, r->owner, r->tag, 1, 0},
                           .require_live_source = r->owner != 0};
}

static void fail(gs_gtk4_qitem *item, GError *err, const char *fallback) {
    bool cancelled = g_error_matches(err, GTK_DIALOG_ERROR, GTK_DIALOG_ERROR_DISMISSED) ||
                     g_error_matches(err, GTK_DIALOG_ERROR, GTK_DIALOG_ERROR_CANCELLED) ||
                     g_error_matches(err, G_IO_ERROR, G_IO_ERROR_CANCELLED);
    item->ev.int_val = cancelled ? 0 : -1;
    if (!cancelled) item->str = g_strdup(err ? err->message : fallback);
}

bool gs_gtk4_add_path(GPtrArray *paths, GFile *file) {
    char *path = file ? g_file_get_path(file) : NULL;
    if (!path) return false;
    g_ptr_array_add(paths, path);
    return true;
}

static void collect_selection(gs_gtk4_qitem *item, GListModel *files, GFile *single, GError *err) {
    if (err || (!files && !single)) {
        fail(item, err, "No file selected");
        return;
    }
    g_autoptr(GPtrArray) paths = g_ptr_array_new_with_free_func(g_free);
    guint n = files ? g_list_model_get_n_items(files) : 1;
    for (guint i = 0; i < n; i++) {
        g_autoptr(GFile) file = files ? g_list_model_get_item(files, i) : g_object_ref(single);
        if (!gs_gtk4_add_path(paths, file)) {
            fail(item, NULL, "Selected location has no local filesystem path");
            return;
        }
    }
    if (!n) {
        item->ev.int_val = 0;
        return;
    }
    if (single) item->str = g_strdup(g_ptr_array_index(paths, 0));
    item->paths = g_steal_pointer(&paths);
}

static void dialog_done(GObject *source, GAsyncResult *res, gpointer data) {
    g_autofree Request *r = data;
    GtkFileDialog *dlg = GTK_FILE_DIALOG(source);
    g_autoptr(GError) err = NULL;
    g_autoptr(GFile) file = NULL;
    g_autoptr(GListModel) files = NULL;
    switch (r->op) {
    case OPEN: file = gtk_file_dialog_open_finish(dlg, res, &err); break;
    case SAVE: file = gtk_file_dialog_save_finish(dlg, res, &err); break;
    case OPEN_MULTIPLE: files = gtk_file_dialog_open_multiple_finish(dlg, res, &err); break;
    case SELECT_FOLDER: file = gtk_file_dialog_select_folder_finish(dlg, res, &err); break;
    default: g_assert_not_reached();
    }
    gs_gtk4_qitem item = result(r);
    collect_selection(&item, files, file, err);
    gs_gtk4_enqueue(item);
}

void gs_gtk4_file_dialog(uint32_t id, int32_t op, gs_gtk4_bytes title, gs_gtk4_bytes name,
                         gs_gtk4_bytes folder, int32_t tag) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!gs_gtk4_active() || (id && !GTK_IS_WINDOW(obj)) || op < OPEN || op > SELECT_FOLDER) return;
    GtkWindow *parent = id ? GTK_WINDOW(obj) : NULL;
    Request *r = request_new(id, tag, op);
    if (!gs_gtk4_valid_text(title) || !gs_gtk4_valid_text(name) ||
        folder.len < 0 || (folder.len && (!folder.data || memchr(folder.data, 0, folder.len)))) {
        gs_gtk4_qitem item = result(r);
        fail(&item, NULL, "Invalid dialog title, name or folder");
        gs_gtk4_enqueue(item);
        g_free(r);
        return;
    }
    g_autoptr(GtkFileDialog) dlg = gtk_file_dialog_new();
    gtk_file_dialog_set_modal(dlg, TRUE);
    if (title.len) {
        g_autofree char *s = g_strndup((const char *)title.data, title.len);
        gtk_file_dialog_set_title(dlg, s);
    }
    if (folder.len) {
        g_autofree char *path = g_strndup((const char *)folder.data, folder.len);
        g_autoptr(GFile) initial = g_file_new_for_path(path);
        gtk_file_dialog_set_initial_folder(dlg, initial);
    }
    if (op == SAVE && name.len) {
        g_autofree char *s = g_strndup((const char *)name.data, name.len);
        gtk_file_dialog_set_initial_name(dlg, s);
    }
    GCancellable *cancel = gs_gtk4_cancel_token();
    switch (op) {
    case OPEN: gtk_file_dialog_open(dlg, parent, cancel, dialog_done, r); break;
    case SAVE: gtk_file_dialog_save(dlg, parent, cancel, dialog_done, r); break;
    case OPEN_MULTIPLE: gtk_file_dialog_open_multiple(dlg, parent, cancel, dialog_done, r); break;
    case SELECT_FOLDER: gtk_file_dialog_select_folder(dlg, parent, cancel, dialog_done, r); break;
    }
}

void gs_gtk4_file_open(uint32_t id, gs_gtk4_bytes title, int32_t tag) {
    gs_gtk4_file_dialog(id, OPEN, title, (gs_gtk4_bytes){0}, (gs_gtk4_bytes){0}, tag);
}

void gs_gtk4_file_save(uint32_t id, gs_gtk4_bytes title, gs_gtk4_bytes name, int32_t tag) {
    gs_gtk4_file_dialog(id, SAVE, title, name, (gs_gtk4_bytes){0}, tag);
}

static GdkClipboard *clipboard(uint32_t id) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    return gs_gtk4_active() && GTK_IS_WIDGET(obj) ? gtk_widget_get_clipboard(GTK_WIDGET(obj)) : NULL;
}

bool gs_gtk4_clipboard_set_text(uint32_t id, gs_gtk4_bytes text) {
    GdkClipboard *clip = clipboard(id);
    if (!clip || !gs_gtk4_valid_text(text)) return false;
    char *s = gs_gtk4_dup_cstr(text);
    if (!s) return false;
    gdk_clipboard_set_text(clip, s);
    free(s);
    return true;
}

bool gs_gtk4_clipboard_has(uint32_t id, int32_t kind, gs_gtk4_bytes mime) {
    GdkClipboard *clip = clipboard(id);
    if (!clip) return false;
    GdkContentFormats *formats = gdk_clipboard_get_formats(clip);
    if (kind == 1) return gdk_content_formats_contain_gtype(formats, G_TYPE_STRING);
    if (kind == 2) return gdk_content_formats_contain_gtype(formats, GDK_TYPE_TEXTURE);
    if (!mime.len || !gs_gtk4_valid_text(mime)) return false;
    g_autofree char *s = g_strndup((const char *)mime.data, mime.len);
    return gdk_content_formats_contain_mime_type(formats, s);
}

static void clipboard_done(GObject *source, GAsyncResult *res, gpointer data) {
    g_autofree Request *r = data;
    g_autoptr(GError) err = NULL;
    GdkClipboard *clip = GDK_CLIPBOARD(source);
    gs_gtk4_qitem item = result(r);
    if (r->op == READ_TEXT) {
        item.str = gdk_clipboard_read_text_finish(clip, res, &err);
        if (!item.str) fail(&item, err, "Clipboard has no text");
    } else {
        g_autoptr(GdkTexture) texture = gdk_clipboard_read_texture_finish(clip, res, &err);
        if (!gs_gtk4_active() || !gs_gtk4_resolve_obj(r->owner)) return;
        if (texture) item.bytes = gdk_texture_save_to_png_bytes(texture);
        if (!item.bytes) fail(&item, err, texture ? "Could not encode PNG" : "Clipboard has no image");
    }
    gs_gtk4_enqueue(item);
}

void gs_gtk4_clipboard_read(uint32_t id, bool image, int32_t tag) {
    GdkClipboard *clip = clipboard(id);
    if (!clip) return;
    Request *r = request_new(id, tag, image ? READ_IMAGE : READ_TEXT);
    if (image) gdk_clipboard_read_texture_async(clip, gs_gtk4_cancel_token(), clipboard_done, r);
    else gdk_clipboard_read_text_async(clip, gs_gtk4_cancel_token(), clipboard_done, r);
}
