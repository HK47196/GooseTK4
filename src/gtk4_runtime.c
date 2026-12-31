#include "gtk4_internal.h"

static uint32_t register_new(GtkWidget *widget) {
    uint32_t id = gs_gtk4_register_obj(G_OBJECT(widget), GTK_IS_WINDOW(widget));
    if (!id) {
        if (GTK_IS_WINDOW(widget)) gtk_window_destroy(GTK_WINDOW(widget));
        else g_object_unref(g_object_ref_sink(widget));
    }
    return id;
}

uint32_t gs_gtk4_label_new(gs_gtk4_bytes label) {
    if (!gs_gtk4_active() || !gs_gtk4_valid_text(label)) return 0;
    char *text = gs_gtk4_dup_cstr(label);
    GtkWidget *w = gtk_label_new(text);
    free(text);
    return register_new(w);
}

uint32_t gs_gtk4_button_new(gs_gtk4_bytes label) {
    if (!gs_gtk4_active() || !gs_gtk4_valid_text(label)) return 0;
    char *text = gs_gtk4_dup_cstr(label);
    GtkWidget *w = label.len ? gtk_button_new_with_label(text) : gtk_button_new();
    free(text);
    return register_new(w);
}

uint32_t gs_gtk4_box_new(int32_t orientation, int32_t spacing) {
    if (!gs_gtk4_active() || (orientation != GTK_ORIENTATION_HORIZONTAL &&
                              orientation != GTK_ORIENTATION_VERTICAL)) return 0;
    return register_new(gtk_box_new(orientation, spacing));
}

uint32_t gs_gtk4_grid_new(void) {
    return gs_gtk4_active() ? register_new(gtk_grid_new()) : 0;
}

uint32_t gs_gtk4_entry_new(void) {
    return gs_gtk4_active() ? register_new(gtk_entry_new()) : 0;
}

uint32_t gs_gtk4_scrolled_window_new(void) {
    return gs_gtk4_active() ? register_new(gtk_scrolled_window_new()) : 0;
}

uint32_t gs_gtk4_popover_new(void) {
    return gs_gtk4_active() ? register_new(gtk_popover_new()) : 0;
}

uint32_t gs_gtk4_overlay_new(void) {
    return gs_gtk4_active() ? register_new(gtk_overlay_new()) : 0;
}

uint32_t gs_gtk4_window_new(void) {
    return gs_gtk4_active() ? register_new(gtk_window_new()) : 0;
}

uint32_t gs_gtk4_menu_button_new(void) {
    return gs_gtk4_active() ? register_new(gtk_menu_button_new()) : 0;
}

uint32_t gs_gtk4_text_view_new(void) {
    return gs_gtk4_active() ? register_new(gtk_text_view_new()) : 0;
}

void gs_gtk4_set_popover(uint32_t id, uint32_t popover) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    GObject *pop = gs_gtk4_resolve_obj(popover);
    if (GTK_IS_MENU_BUTTON(obj) && GTK_IS_POPOVER(pop))
        gtk_menu_button_set_popover(GTK_MENU_BUTTON(obj), GTK_WIDGET(pop));
}

uint32_t gs_gtk4_pick(uint32_t id, double x, double y) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!GTK_IS_WIDGET(obj)) return 0;
    return gs_gtk4_borrow_widget(gtk_widget_pick(GTK_WIDGET(obj), x, y, GTK_PICK_DEFAULT));
}

bool gs_gtk4_bounds(uint32_t id, uint32_t target, float *x, float *y, float *width, float *height) {
    GObject *a = gs_gtk4_resolve_obj(id);
    GObject *b = gs_gtk4_resolve_obj(target);
    graphene_rect_t rect;
    if (!GTK_IS_WIDGET(a) || !GTK_IS_WIDGET(b) ||
        !gtk_widget_compute_bounds(GTK_WIDGET(a), GTK_WIDGET(b), &rect)) return false;
    *x = rect.origin.x;
    *y = rect.origin.y;
    *width = rect.size.width;
    *height = rect.size.height;
    return true;
}

uint32_t gs_gtk4_adjustment(uint32_t id, bool vertical) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    if (!GTK_IS_SCROLLED_WINDOW(obj)) return 0;
    GtkScrolledWindow *w = GTK_SCROLLED_WINDOW(obj);
    GtkAdjustment *adj = vertical ? gtk_scrolled_window_get_vadjustment(w)
                                  : gtk_scrolled_window_get_hadjustment(w);
    return gs_gtk4_register_obj(G_OBJECT(adj), false);
}

static GtkAdjustment *adjustment(uint32_t id) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    return GTK_IS_ADJUSTMENT(obj) ? GTK_ADJUSTMENT(obj) : NULL;
}

void gs_gtk4_adjustment_release(uint32_t id) {
    if (adjustment(id)) gs_gtk4_release_slot(id);
}

double gs_gtk4_adjustment_value(uint32_t id) {
    GtkAdjustment *a = adjustment(id);
    return a ? gtk_adjustment_get_value(a) : 0;
}

void gs_gtk4_adjustment_set_value(uint32_t id, double value) {
    GtkAdjustment *a = adjustment(id);
    if (a) gtk_adjustment_set_value(a, value);
}

double gs_gtk4_adjustment_upper(uint32_t id) {
    GtkAdjustment *a = adjustment(id);
    return a ? gtk_adjustment_get_upper(a) : 0;
}

double gs_gtk4_adjustment_page_size(uint32_t id) {
    GtkAdjustment *a = adjustment(id);
    return a ? gtk_adjustment_get_page_size(a) : 0;
}

void gs_gtk4_adjustment_clamp_page(uint32_t id, double lower, double upper) {
    GtkAdjustment *a = adjustment(id);
    if (a && lower <= upper) gtk_adjustment_clamp_page(a, lower, upper);
}

static GtkTextBuffer *buffer(uint32_t id) {
    GObject *obj = gs_gtk4_resolve_obj(id);
    return GTK_IS_TEXT_VIEW(obj) ? gtk_text_view_get_buffer(GTK_TEXT_VIEW(obj)) : NULL;
}

int32_t gs_gtk4_cursor_offset(uint32_t id) {
    GtkTextBuffer *buf = buffer(id);
    if (!buf) return 0;
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_mark(buf, &it, gtk_text_buffer_get_insert(buf));
    return gtk_text_iter_get_offset(&it);
}

void gs_gtk4_set_cursor_offset(uint32_t id, int32_t offset) {
    GtkTextBuffer *buf = buffer(id);
    if (!buf) return;
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_offset(buf, &it, MAX(0, offset));
    gtk_text_buffer_place_cursor(buf, &it);
}

static bool text_iters(GtkTextBuffer *buf, int32_t start, int32_t end, GtkTextIter *a, GtkTextIter *b) {
    if (!buf || start < 0 || end < start || end > gtk_text_buffer_get_char_count(buf)) return false;
    gtk_text_buffer_get_iter_at_offset(buf, a, start);
    gtk_text_buffer_get_iter_at_offset(buf, b, end);
    return true;
}

void gs_gtk4_text_range(uint32_t id, int32_t start, int32_t end, gs_rref out) {
    GtkTextBuffer *buf = buffer(id);
    GtkTextIter a, b;
    if (!text_iters(buf, start, end, &a, &b)) return;
    g_autofree char *s = gtk_text_buffer_get_text(buf, &a, &b, TRUE);
    gs_gtk4_append_cstr(out, s);
}

bool gs_gtk4_replace_range(uint32_t id, int32_t start, int32_t end, gs_gtk4_bytes text) {
    GtkTextBuffer *buf = buffer(id);
    GtkTextIter a, b;
    if (text.len > G_MAXINT || !gs_gtk4_valid_text(text) || !text_iters(buf, start, end, &a, &b)) return false;
    gtk_text_buffer_begin_user_action(buf);
    if (start != end) gtk_text_buffer_delete(buf, &a, &b);
    if (text.len) gtk_text_buffer_insert(buf, &a, (const char *)text.data, (int)text.len);
    gtk_text_buffer_place_cursor(buf, &a);
    gtk_text_buffer_end_user_action(buf);
    return true;
}

void gs_gtk4_user_action(uint32_t id, bool begin) {
    GtkTextBuffer *buf = buffer(id);
    if (!buf) return;
    if (begin) gtk_text_buffer_begin_user_action(buf);
    else gtk_text_buffer_end_user_action(buf);
}

bool gs_gtk4_insert_markup(uint32_t id, gs_gtk4_bytes markup) {
    GtkTextBuffer *buf = buffer(id);
    if (!buf || markup.len > G_MAXINT || !gs_gtk4_valid_text(markup)) return false;
    if (!markup.len) return true;
    /* GTK requires a terminator even when passed an explicit byte count. */
    g_autofree char *s = g_strndup((const char *)markup.data, (gsize)markup.len);
    if (!pango_parse_markup(s, (int)markup.len, 0, NULL, NULL, NULL, NULL)) return false;
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_mark(buf, &it, gtk_text_buffer_get_insert(buf));
    gtk_text_buffer_begin_user_action(buf);
    gtk_text_buffer_insert_markup(buf, &it, s, (int)markup.len);
    gtk_text_buffer_end_user_action(buf);
    return true;
}
