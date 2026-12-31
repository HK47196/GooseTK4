namespace gtk4;
import gen_widgets;
import runtime;

struct Connection { connection_id: u32 }
struct KeyEvent { keyval: u32, keycode: u32, modifiers: u32 }
struct PointerEvent { x: f64, y: f64, button: u32, target: Widget }

let PHASE_NONE:    i32 = 0;
let PHASE_CAPTURE: i32 = 1;
let PHASE_BUBBLE:  i32 = 2;
let PHASE_TARGET:  i32 = 3;

let MOD_SHIFT:   u32 = 1;
let MOD_CONTROL: u32 = 4;
let MOD_ALT:     u32 = 8;
let MOD_SUPER:   u32 = 67108864;
let MOD_META:    u32 = 268435456;

let KEY_RETURN:   u32 = 0xff0d;
let KEY_KP_ENTER: u32 = 0xff8d;
let KEY_TAB:      u32 = 0xff09;
let KEY_ESCAPE:   u32 = 0xff1b;
let KEY_UP:       u32 = 0xff52;
let KEY_DOWN:     u32 = 0xff54;

struct KeyRule {
    keyval:          u32,
    required:        u32    = 0,
    forbidden:       u32    = 0,
    mapped:          Widget = Widget { widget_id: 0 },
    focused:         Widget = Widget { widget_id: 0 },
    require_texture: bool   = false,
    consume:         bool   = true,
    filter_ime:      bool   = false,
}

extern fn raw_event_key(keyval: u32&, code: u32&, mods: u32&) = "gs_gtk4_event_key";
extern fn raw_event_pointer(x: f64&, y: f64&, button: u32&, target: u32&) = "gs_gtk4_event_pointer";
extern fn raw_on_signal(id: u32, name: const u8[:], tag: i32) -> u32 = "gs_gtk4_on_signal";
extern fn raw_connect(id: u32, signal: i32, tag: i32) -> u32 = "gs_gtk4_connect";
extern fn raw_disconnect(id: u32) = "gs_gtk4_disconnect";
extern fn raw_activate_link(id: u32, handled: bool, tag: i32) -> u32 = "gs_gtk4_activate_link";
extern fn raw_center_overlay(id: u32, child: u32, max_width: i32) -> u32 = "gs_gtk4_center_overlay";
extern fn raw_controller(id: u32, signal: i32, phase: i32, tag: i32) -> u32 = "gs_gtk4_controller";
extern fn raw_set_phase(id: u32, phase: i32) = "gs_gtk4_set_phase";
extern fn raw_set_enabled(id: u32, enabled: bool) = "gs_gtk4_set_enabled";
extern fn raw_key_rule(id: u32, keyval: u32, required: u32, forbidden: u32, mapped: u32, focused: u32, texture: bool, consume: bool, filter_ime: bool, tag: i32) -> bool = "gs_gtk4_key_rule";
extern fn raw_key_enabled(id: u32, tag: i32, enabled: bool) = "gs_gtk4_key_enabled";
extern fn raw_clear_keys(id: u32) = "gs_gtk4_clear_keys";

fn event_key() -> KeyEvent {
    var k = default<KeyEvent>();
    raw_event_key(k.keyval, k.keycode, k.modifiers);
    return k;
}

fn event_pointer() -> PointerEvent {
    var p = default<PointerEvent>();
    raw_event_pointer(p.x, p.y, p.button, p.target.widget_id);
    return p;
}

fn on_signal<W>(w: W, name: const u8[:], tag: i32) -> Connection {
    return Connection { connection_id: raw_on_signal(w.widget_id, name, tag) };
}

fn on_clicked(w: Button, tag: i32) -> Connection {
    return Connection { connection_id: raw_connect(w.widget_id, 1, tag) };
}

fn on_changed(w: Entry, tag: i32) -> Connection {
    return Connection { connection_id: raw_connect(w.widget_id, 2, tag) };
}

fn on_changed(a: Adjustment, tag: i32) -> Connection {
    return Connection { connection_id: raw_connect(a.adjustment_id, 3, tag) };
}

fn on_value_changed(a: Adjustment, tag: i32) -> Connection {
    return Connection { connection_id: raw_connect(a.adjustment_id, 4, tag) };
}

fn on_text_changed(w: TextView, tag: i32) {
    let _id = raw_connect(w.widget_id, 5, tag);
}

fn on_cursor_changed(w: TextView, tag: i32) {
    let _id = raw_connect(w.widget_id, 6, tag);
}

fn on_activate_link(w: Label, handled: bool, tag: i32) -> Connection {
    return Connection { connection_id: raw_activate_link(w.widget_id, handled, tag) };
}

fn center_overlay<W>(w: Overlay, child: W, max_width: i32) -> Connection {
    return Connection { connection_id: raw_center_overlay(w.widget_id, child.widget_id, max_width) };
}

fn key_controller<W>(w: W, phase: i32) -> Connection {
    return Connection { connection_id: raw_controller(w.widget_id, 9, phase, 0) };
}

fn on_pressed<W>(w: W, phase: i32, tag: i32) -> Connection {
    return Connection { connection_id: raw_controller(w.widget_id, 10, phase, tag) };
}

fn on_file_drop<W>(w: W, phase: i32, tag: i32) -> Connection {
    return Connection { connection_id: raw_controller(w.widget_id, 11, phase, tag) };
}

fn disconnect(c: Connection) { raw_disconnect(c.connection_id); }
fn set_enabled(c: Connection, enabled: bool) { raw_set_enabled(c.connection_id, enabled); }
fn set_propagation_phase(c: Connection, phase: i32) { raw_set_phase(c.connection_id, phase); }
fn add_key_rule(c: Connection, rule: KeyRule, tag: i32) -> bool {
    return raw_key_rule(c.connection_id, rule.keyval, rule.required, rule.forbidden,
        rule.mapped.widget_id, rule.focused.widget_id, rule.require_texture, rule.consume, rule.filter_ime, tag);
}
fn set_key_enabled(c: Connection, tag: i32, enabled: bool) {
    raw_key_enabled(c.connection_id, tag, enabled);
}
fn clear_key_rules(c: Connection) { raw_clear_keys(c.connection_id); }
