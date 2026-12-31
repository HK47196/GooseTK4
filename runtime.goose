namespace gtk4;
import gen_widgets;

let ALIGN_FILL:            i32 = 0;
let ALIGN_START:           i32 = 1;
let ALIGN_END:             i32 = 2;
let ALIGN_CENTER:          i32 = 3;
let ALIGN_BASELINE_FILL:   i32 = 4;
let ALIGN_BASELINE_CENTER: i32 = 5;

let ELLIPSIZE_NONE:   i32 = 0;
let ELLIPSIZE_START:  i32 = 1;
let ELLIPSIZE_MIDDLE: i32 = 2;
let ELLIPSIZE_END:    i32 = 3;

let WRAP_WORD:      i32 = 0;
let WRAP_CHAR:      i32 = 1;
let WRAP_WORD_CHAR: i32 = 2;

let POLICY_ALWAYS:    i32 = 0;
let POLICY_AUTOMATIC: i32 = 1;
let POLICY_NEVER:     i32 = 2;
let POLICY_EXTERNAL:  i32 = 3;

extern fn raw_label_new(text: const u8[:]) -> u32 = "gs_gtk4_label_new";
fn label_new(text: const u8[:]) -> Label {
    return Label { widget_id: raw_label_new(text) };
}

extern fn raw_button_new(label: const u8[:]) -> u32 = "gs_gtk4_button_new";
fn button_new(label: const u8[:]) -> Button {
    return Button { widget_id: raw_button_new(label) };
}

extern fn raw_box_new(orientation: i32, spacing: i32) -> u32 = "gs_gtk4_box_new";
fn box_new(orientation: i32, spacing: i32) -> Box {
    return Box { widget_id: raw_box_new(orientation, spacing) };
}

extern fn raw_grid_new() -> u32 = "gs_gtk4_grid_new";
fn grid_new() -> Grid {
    return Grid { widget_id: raw_grid_new() };
}

extern fn raw_entry_new() -> u32 = "gs_gtk4_entry_new";
fn entry_new() -> Entry {
    return Entry { widget_id: raw_entry_new() };
}

extern fn raw_scrolled_window_new() -> u32 = "gs_gtk4_scrolled_window_new";
fn scrolled_window_new() -> ScrolledWindow {
    return ScrolledWindow { widget_id: raw_scrolled_window_new() };
}

extern fn raw_popover_new() -> u32 = "gs_gtk4_popover_new";
fn popover_new() -> Popover {
    return Popover { widget_id: raw_popover_new() };
}

extern fn raw_overlay_new() -> u32 = "gs_gtk4_overlay_new";
fn overlay_new() -> Overlay {
    return Overlay { widget_id: raw_overlay_new() };
}

extern fn raw_window_new() -> u32 = "gs_gtk4_window_new";
fn window_new() -> Window {
    return Window { widget_id: raw_window_new() };
}

extern fn raw_menu_button_new() -> u32 = "gs_gtk4_menu_button_new";
fn menu_button_new() -> MenuButton {
    return MenuButton { widget_id: raw_menu_button_new() };
}

extern fn raw_text_view_new() -> u32 = "gs_gtk4_text_view_new";
fn text_view_new() -> TextView {
    return TextView { widget_id: raw_text_view_new() };
}

fn button_new() -> Button { return button_new(""); }
fn label_new() -> Label { return label_new(""); }

extern fn raw_set_popover(id: u32, popover: u32) = "gs_gtk4_set_popover";
fn set_popover(w: MenuButton, popover: Popover) {
    raw_set_popover(w.widget_id, popover.widget_id);
}

struct Bounds { x: f32, y: f32, width: f32, height: f32 }
extern fn raw_bounds(id: u32, target: u32, x: f32&, y: f32&, width: f32&, height: f32&) -> bool = "gs_gtk4_bounds";
extern fn raw_pick(id: u32, x: f64, y: f64) -> u32 = "gs_gtk4_pick";

fn compute_bounds<W, T>(w: W, target: T) -> Bounds, bool {
    var r = default<Bounds>();
    let ok = raw_bounds(w.widget_id, target.widget_id, r.x, r.y, r.width, r.height);
    return r, ok;
}

fn pick<W>(w: W, x: f64, y: f64) -> Widget {
    return Widget { widget_id: raw_pick(w.widget_id, x, y) };
}

struct Adjustment { adjustment_id: u32 }
extern fn raw_adjustment(id: u32, vertical: bool) -> u32 = "gs_gtk4_adjustment";
extern fn raw_adjustment_release(id: u32) = "gs_gtk4_adjustment_release";
extern fn raw_adjustment_value(id: u32) -> f64 = "gs_gtk4_adjustment_value";
extern fn raw_adjustment_set_value(id: u32, val: f64) = "gs_gtk4_adjustment_set_value";
extern fn raw_adjustment_upper(id: u32) -> f64 = "gs_gtk4_adjustment_upper";
extern fn raw_adjustment_page_size(id: u32) -> f64 = "gs_gtk4_adjustment_page_size";
extern fn raw_adjustment_clamp_page(id: u32, lower: f64, upper: f64) = "gs_gtk4_adjustment_clamp_page";

fn vadjustment(w: ScrolledWindow) -> Adjustment {
    return Adjustment { adjustment_id: raw_adjustment(w.widget_id, true) };
}
fn hadjustment(w: ScrolledWindow) -> Adjustment {
    return Adjustment { adjustment_id: raw_adjustment(w.widget_id, false) };
}
fn release_adjustment(a: Adjustment) { raw_adjustment_release(a.adjustment_id); }
fn value(a: Adjustment) -> f64 { return raw_adjustment_value(a.adjustment_id); }
fn set_value(a: Adjustment, val: f64) { raw_adjustment_set_value(a.adjustment_id, val); }
fn upper(a: Adjustment) -> f64 { return raw_adjustment_upper(a.adjustment_id); }
fn page_size(a: Adjustment) -> f64 { return raw_adjustment_page_size(a.adjustment_id); }
fn clamp_page(a: Adjustment, lower: f64, upper: f64) {
    raw_adjustment_clamp_page(a.adjustment_id, lower, upper);
}

extern fn raw_cursor_offset(id: u32) -> i32 = "gs_gtk4_cursor_offset";
extern fn raw_set_cursor_offset(id: u32, offset: i32) = "gs_gtk4_set_cursor_offset";
extern fn raw_text_range(id: u32, start: i32, end: i32, out: u8[>..]&) = "gs_gtk4_text_range";
extern fn raw_replace_range(id: u32, start: i32, end: i32, text: const u8[:]) -> bool = "gs_gtk4_replace_range";
extern fn raw_user_action(id: u32, begin: bool) = "gs_gtk4_user_action";
extern fn raw_insert_markup(id: u32, markup: const u8[:]) -> bool = "gs_gtk4_insert_markup";

fn cursor_offset(w: TextView) -> i32 { return raw_cursor_offset(w.widget_id); }
fn set_cursor_offset(w: TextView, offset: i32) { raw_set_cursor_offset(w.widget_id, offset); }
fn text_range(w: TextView, start: i32, end: i32) -> u8[>..] {
    var out: u8[>..] = [];
    raw_text_range(w.widget_id, start, end, out);
    return out;
}
fn replace_range(w: TextView, start: i32, end: i32, text: const u8[:]) -> bool {
    return raw_replace_range(w.widget_id, start, end, text);
}
fn begin_user_action(w: TextView) { raw_user_action(w.widget_id, true); }
fn end_user_action(w: TextView) { raw_user_action(w.widget_id, false); }
fn insert_markup(w: TextView, markup: const u8[:]) -> bool {
    return raw_insert_markup(w.widget_id, markup);
}
