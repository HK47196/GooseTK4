// Thin Goose wrapper over GTK4 (src/gtk4_shim.c + GIR-generated src/gtk4_gen.c).
// All GTK signal callbacks enqueue events inside C and never re-enter Goose.
// GTK4 initialization is strictly once per process.
namespace gtk4;
import gen_widgets;
import runtime;
import input;

let EVENT_SIGNAL:          i32 = 1;
let EVENT_WINDOW_CLOSE:    i32 = 2;
let EVENT_CLOSE_REQUESTED: i32 = 3;
let EVENT_ACTION:          i32 = 4;
let EVENT_DIALOG_RESULT:   i32 = 5;
let EVENT_TIMER:           i32 = 6;
let EVENT_CLIPBOARD:       i32 = 7;
let EVENT_KEY:             i32 = 8;
let EVENT_CLICK:           i32 = 9;
let EVENT_DROP:            i32 = 10;

let POLL_QUIT:  i32 = 0;
let POLL_EVENT: i32 = 1;
let POLL_IDLE:  i32 = 2;
let POLL_WAKE:  i32 = 3;

struct Event {
    kind:    i32,
    source:  u32,
    tag:     i32,
    int_val: i32,
    f64_val: f64,
}

// Non-widget handles use distinct field names so generic <W> widget helpers reject them.
struct App { app_id: u32 }
struct Builder { builder_id: u32 }
struct CssProvider { provider_id: u32 }
struct Timer { timer_id: u32 }
struct ListStore { store_id: u32 }

extern fn raw_init() -> bool = "gs_gtk4_init";
extern fn raw_set_app_id(app_id: const u8[:], app_name: const u8[:]) = "gs_gtk4_set_app_id";
extern fn raw_shutdown() = "gs_gtk4_shutdown";
extern fn quit() = "gs_gtk4_quit";
extern fn poll_event(out: Event&, timeout_ms: i32) -> i32 = "gs_gtk4_poll_event";
extern fn raw_event_str(out: u8[>..]&) = "gs_gtk4_event_str";
extern fn wake_token() -> u64 = "gs_gtk4_wake_token_get";

extern fn raw_window_set_confirm_close(win_id: u32, confirm: bool, tag: i32) = "gs_gtk4_window_set_confirm_close";
extern fn raw_window_force_close(win_id: u32) = "gs_gtk4_window_force_close";
extern fn raw_window_add_action(win_id: u32, name: const u8[:], tag: i32) = "gs_gtk4_window_add_action";

extern fn raw_alert_choose(
    win_id:      u32,
    message:     const u8[:],
    detail:      const u8[:],
    buttons_nl:  const u8[:],
    default_btn: i32,
    cancel_btn:  i32,
    tag:         i32,
) = "gs_gtk4_alert_choose";
extern fn raw_file_open(win_id: u32, title: const u8[:], tag: i32) = "gs_gtk4_file_open";
extern fn raw_file_save(win_id: u32, title: const u8[:], initial_name: const u8[:], tag: i32) = "gs_gtk4_file_save";

extern fn raw_timer_start(interval_ms: u32, tag: i32) -> u32 = "gs_gtk4_timer_start";
extern fn raw_timer_stop(timer_id: u32) = "gs_gtk4_timer_stop";

extern fn raw_load_css(css: const u8[:]) -> u32 = "gs_gtk4_load_css";
extern fn raw_css_update(provider_id: u32, css: const u8[:]) = "gs_gtk4_css_update";

extern fn raw_builder_new() -> u32 = "gs_gtk4_builder_new";
extern fn raw_builder_bind_signal(builder_id: u32, name: const u8[:], tag: i32) = "gs_gtk4_builder_bind_signal";
extern fn raw_builder_load_string(builder_id: u32, xml: const u8[:]) -> bool = "gs_gtk4_builder_load_string";
extern fn raw_builder_object(builder_id: u32, name: const u8[:]) -> u32 = "gs_gtk4_builder_object";
extern fn raw_builder_release(builder_id: u32) = "gs_gtk4_builder_release";

extern fn raw_liststore_new() -> u32 = "gs_gtk4_liststore_new";
extern fn raw_liststore_release(store_id: u32) = "gs_gtk4_liststore_release";
extern fn raw_liststore_append(store_id: u32, row_id: i64, title: const u8[:], subtitle: const u8[:]) = "gs_gtk4_liststore_append";
extern fn raw_liststore_clear(store_id: u32) = "gs_gtk4_liststore_clear";
extern fn raw_liststore_remove(store_id: u32, index: u32) = "gs_gtk4_liststore_remove";
extern fn raw_liststore_len(store_id: u32) -> u32 = "gs_gtk4_liststore_len";
extern fn raw_liststore_get_row_id(store_id: u32, index: u32) -> i64 = "gs_gtk4_liststore_get_row_id";
extern fn raw_liststore_get_title(store_id: u32, index: u32, out: u8[>..]&) = "gs_gtk4_liststore_get_title";
extern fn raw_listview_bind_store(listview_id: u32, store_id: u32) = "gs_gtk4_listview_bind_store";

extern fn raw_dropdown_set_items_nl(id: u32, items_nl: const u8[:]) = "gs_gtk4_dropdown_set_items_nl";
extern fn raw_picture_set_rgba8(id: u32, width: i32, height: i32, pixels: const u8[:]) = "gs_gtk4_picture_set_rgba8";

extern fn raw_textview_get_text(id: u32, out: u8[>..]&) = "gs_gtk4_textview_get_text";
extern fn raw_textview_set_text(id: u32, text: const u8[:]) -> bool = "gs_gtk4_textview_set_text";
extern fn raw_textview_insert_at_cursor(id: u32, text: const u8[:]) -> bool = "gs_gtk4_textview_insert_at_cursor";
extern fn raw_textview_line_count(id: u32) -> i32 = "gs_gtk4_textview_line_count";
extern fn raw_textview_get_modified(id: u32) -> bool = "gs_gtk4_textview_get_modified";
extern fn raw_textview_set_modified(id: u32, modified: bool) = "gs_gtk4_textview_set_modified";
extern fn raw_textview_cursor_line_col(id: u32, out_line: i32&, out_col: i32&) = "gs_gtk4_textview_cursor_line_col";
extern fn raw_textview_select_range(id: u32, start_char: i32, end_char: i32) = "gs_gtk4_textview_select_range";
extern fn raw_textview_replace_selection(id: u32, replacement: const u8[:]) -> bool = "gs_gtk4_textview_replace_selection";
extern fn raw_textview_replace_all_text(id: u32, text: const u8[:]) -> bool = "gs_gtk4_textview_replace_all_text";
extern fn raw_textview_set_wrap(id: u32, wrap: bool) = "gs_gtk4_textview_set_wrap";
extern fn raw_textview_undo(id: u32) = "gs_gtk4_textview_undo";
extern fn raw_textview_redo(id: u32) = "gs_gtk4_textview_redo";

trusted fn init() -> linear App {
    if !raw_init() {
        abort("gtk4::init failed (already initialized, or no DISPLAY/WAYLAND_DISPLAY?)");
    }
    return App { app_id: 1 };
}

fn set_app_id(app_id: const u8[:], app_name: const u8[:]) {
    raw_set_app_id(app_id, app_name);
}

trusted fn shutdown(app: linear App) {
    let _id = app.app_id;
    raw_shutdown();
}

fn event_str() -> u8[>..] {
    var out: u8[>..] = [];
    raw_event_str(out);
    return out;
}

fn set_confirm_close(w: Window, confirm: bool, tag: i32) {
    raw_window_set_confirm_close(w.widget_id, confirm, tag);
}

fn force_close(w: Window) {
    raw_window_force_close(w.widget_id);
}

fn add_action(w: Window, name: const u8[:], tag: i32) {
    raw_window_add_action(w.widget_id, name, tag);
}

fn alert_choose(
    w:           Window,
    message:     const u8[:],
    detail:      const u8[:],
    buttons_nl:  const u8[:],
    default_btn: i32,
    cancel_btn:  i32,
    tag:         i32,
) {
    raw_alert_choose(w.widget_id, message, detail, buttons_nl, default_btn, cancel_btn, tag);
}

fn file_open(w: Window, title: const u8[:], tag: i32) {
    raw_file_open(w.widget_id, title, tag);
}

fn file_save(w: Window, title: const u8[:], initial_name: const u8[:], tag: i32) {
    raw_file_save(w.widget_id, title, initial_name, tag);
}

fn timer_start(interval_ms: u32, tag: i32) -> Timer {
    return Timer { timer_id: raw_timer_start(interval_ms, tag) };
}

fn timer_stop(t: Timer) {
    if t.timer_id != 0 {
        raw_timer_stop(t.timer_id);
    }
}

fn load_css(css: const u8[:]) -> CssProvider {
    return CssProvider { provider_id: raw_load_css(css) };
}

fn update(p: CssProvider, css: const u8[:]) {
    raw_css_update(p.provider_id, css);
}

trusted fn builder_new() -> linear Builder {
    let id = raw_builder_new();
    if id == 0 {
        abort("gtk4::builder_new failed");
    }
    return Builder { builder_id: id };
}

fn bind_signal(b: Builder, name: const u8[:], tag: i32) {
    raw_builder_bind_signal(b.builder_id, name, tag);
}

fn load_string(b: Builder, xml: const u8[:]) -> bool {
    return raw_builder_load_string(b.builder_id, xml);
}

trusted fn release(b: linear Builder) {
    raw_builder_release(b.builder_id);
}

fn object_id(b: Builder, name: const u8[:]) -> u32 {
    let id = raw_builder_object(b.builder_id, name);
    if id == 0 {
        abort(str("gtk4: missing object id: ", name));
    }
    return id;
}

trusted fn liststore_new() -> linear ListStore {
    let id = raw_liststore_new();
    if id == 0 {
        abort("gtk4::liststore_new failed");
    }
    return ListStore { store_id: id };
}

trusted fn liststore_release(s: linear ListStore) {
    raw_liststore_release(s.store_id);
}

fn append_row(s: ListStore, row_id: i64, title: const u8[:], subtitle: const u8[:]) {
    raw_liststore_append(s.store_id, row_id, title, subtitle);
}

fn clear_rows(s: ListStore) {
    raw_liststore_clear(s.store_id);
}

fn remove_row(s: ListStore, index: u32) {
    raw_liststore_remove(s.store_id, index);
}

fn row_count(s: ListStore) -> u32 {
    return raw_liststore_len(s.store_id);
}

fn row_id_at(s: ListStore, index: u32) -> i64 {
    return raw_liststore_get_row_id(s.store_id, index);
}

fn row_title_at(s: ListStore, index: u32) -> u8[>..] {
    var out: u8[>..] = [];
    raw_liststore_get_title(s.store_id, index, out);
    return out;
}

fn bind_store(lv: ListView, s: ListStore) {
    raw_listview_bind_store(lv.widget_id, s.store_id);
}

fn set_items(dd: DropDown, items_nl: const u8[:]) {
    raw_dropdown_set_items_nl(dd.widget_id, items_nl);
}

fn set_rgba8(pic: Picture, width: i32, height: i32, pixels: const u8[:]) {
    raw_picture_set_rgba8(pic.widget_id, width, height, pixels);
}

fn textview_text(w: TextView) -> u8[>..] {
    var out: u8[>..] = [];
    raw_textview_get_text(w.widget_id, out);
    return out;
}

fn set_textview_text(w: TextView, text: const u8[:]) -> bool {
    return raw_textview_set_text(w.widget_id, text);
}

fn insert_text(w: TextView, text: const u8[:]) -> bool {
    return raw_textview_insert_at_cursor(w.widget_id, text);
}

fn line_count(w: TextView) -> i32 {
    return raw_textview_line_count(w.widget_id);
}

fn modified(w: TextView) -> bool {
    return raw_textview_get_modified(w.widget_id);
}

fn set_modified(w: TextView, m: bool) {
    raw_textview_set_modified(w.widget_id, m);
}

fn cursor_line_col(w: TextView) -> i32, i32 {
    var ln:  i32 = 1;
    var col: i32 = 1;
    raw_textview_cursor_line_col(w.widget_id, ln, col);
    return ln, col;
}

fn select_range(w: TextView, start_char: i32, end_char: i32) {
    raw_textview_select_range(w.widget_id, start_char, end_char);
}

fn replace_selection(w: TextView, replacement: const u8[:]) -> bool {
    return raw_textview_replace_selection(w.widget_id, replacement);
}

fn replace_all_text(w: TextView, text: const u8[:]) -> bool {
    return raw_textview_replace_all_text(w.widget_id, text);
}

fn set_wrap(w: TextView, wrap: bool) {
    raw_textview_set_wrap(w.widget_id, wrap);
}

fn undo(w: TextView) {
    raw_textview_undo(w.widget_id);
}

fn redo(w: TextView) {
    raw_textview_redo(w.widget_id);
}

extern fn raw_event_bytes(out: u8[>..]&) = "gs_gtk4_event_bytes";
extern fn event_path_count() -> u32 = "gs_gtk4_event_path_count";
extern fn raw_event_path(index: u32, out: u8[>..]&) = "gs_gtk4_event_path";
extern fn raw_event_path_display(index: u32, out: u8[>..]&) = "gs_gtk4_event_path_display";

fn event_bytes() -> u8[>..] {
    var out: u8[>..] = [];
    raw_event_bytes(out);
    return out;
}

fn event_path(index: u32) -> u8[>..] {
    var out: u8[>..] = [];
    raw_event_path(index, out);
    return out;
}

fn event_path_display(index: u32) -> u8[>..] {
    var out: u8[>..] = [];
    raw_event_path_display(index, out);
    return out;
}

extern fn raw_file_dialog(id: u32, mode: i32, title: const u8[:], name: const u8[:], folder: const u8[:], tag: i32) = "gs_gtk4_file_dialog";

fn file_open(w: Window, title: const u8[:], initial_folder: const u8[:], tag: i32) {
    raw_file_dialog(w.widget_id, 0, title, "", initial_folder, tag);
}

fn file_save(w: Window, title: const u8[:], initial_name: const u8[:], initial_folder: const u8[:], tag: i32) {
    raw_file_dialog(w.widget_id, 1, title, initial_name, initial_folder, tag);
}

fn file_open_multiple(w: Window, title: const u8[:], initial_folder: const u8[:], tag: i32) {
    raw_file_dialog(w.widget_id, 2, title, "", initial_folder, tag);
}

fn file_open_multiple(w: Window, title: const u8[:], tag: i32) {
    file_open_multiple(w, title, "", tag);
}

fn select_folder(w: Window, title: const u8[:], initial_folder: const u8[:], tag: i32) {
    raw_file_dialog(w.widget_id, 3, title, "", initial_folder, tag);
}

fn select_folder(w: Window, title: const u8[:], tag: i32) {
    select_folder(w, title, "", tag);
}

extern fn raw_clipboard_set_text(id: u32, text: const u8[:]) -> bool = "gs_gtk4_clipboard_set_text";
extern fn raw_clipboard_has(id: u32, kind: i32, mime: const u8[:]) -> bool = "gs_gtk4_clipboard_has";
extern fn raw_clipboard_read(id: u32, image: bool, tag: i32) = "gs_gtk4_clipboard_read";

fn clipboard_set_text<W>(w: W, text: const u8[:]) -> bool {
    return raw_clipboard_set_text(w.widget_id, text);
}

fn clipboard_has_text<W>(w: W) -> bool {
    return raw_clipboard_has(w.widget_id, 1, "");
}

fn clipboard_has_texture<W>(w: W) -> bool {
    return raw_clipboard_has(w.widget_id, 2, "");
}

fn clipboard_has_mime<W>(w: W, mime: const u8[:]) -> bool {
    return raw_clipboard_has(w.widget_id, 0, mime);
}

fn clipboard_read_text<W>(w: W, tag: i32) {
    raw_clipboard_read(w.widget_id, false, tag);
}

fn clipboard_read_texture<W>(w: W, tag: i32) {
    raw_clipboard_read(w.widget_id, true, tag);
}
