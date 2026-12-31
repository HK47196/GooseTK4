// Unified binary-typelib GIR code generator for Goose + GTK4.
// Queries *.typelib directly via libgirepository-2.0 (no .gir XML parsing, no C shim).
//
// Subcommands:
//   api [--typelib-dir <dir>] --out-c <path> --out-goose <path>
//   ui  <ui_file> [--typelib-dir <dir>] [--out <path>] [--embed-path <path>]
//       [--namespace <ns>] [--struct-name <name>] [--enum-name <name>] [--check-only]
import std;
import os;
import ffi;
import dictionary;

extern "girepository" {
    fn gi_repository_new() -> u64;
    fn gi_repository_prepend_search_path(repo: u64, dir: const u8&);
    fn gi_repository_require(repo: u64, ns: const u8&, ver: const u8&, flags: u32, err: u64&) -> u64;
    fn gi_repository_get_immediate_dependencies(repo: u64, ns: const u8&, n_out: u64&) -> u64;
    fn gi_repository_get_loaded_namespaces(repo: u64, n_out: u64&) -> u64;
    fn gi_repository_get_n_infos(repo: u64, ns: const u8&) -> u32;
    fn gi_repository_get_info(repo: u64, ns: const u8&, idx: u32) -> u64;
    fn gi_repository_find_by_name(repo: u64, ns: const u8&, name: const u8&) -> u64;
    fn gi_base_info_unref(info: u64);
    fn gi_base_info_get_name(info: u64) -> u64;
    fn gi_base_info_get_namespace(info: u64) -> u64;
    fn gi_object_info_get_type() -> u64;
    fn gi_interface_info_get_type() -> u64;
    fn gi_registered_type_info_get_type() -> u64;
    fn gi_registered_type_info_get_type_name(info: u64) -> u64;
    fn gi_object_info_get_parent(info: u64) -> u64;
    fn gi_object_info_get_n_interfaces(info: u64) -> u32;
    fn gi_object_info_get_interface(info: u64, n: u32) -> u64;
    fn gi_object_info_get_n_properties(info: u64) -> u32;
    fn gi_object_info_get_property(info: u64, n: u32) -> u64;
    fn gi_object_info_find_method(info: u64, name: const u8&) -> u64;
    fn gi_object_info_find_signal(info: u64, name: const u8&) -> u64;
    fn gi_interface_info_get_n_prerequisites(info: u64) -> u32;
    fn gi_interface_info_get_prerequisite(info: u64, n: u32) -> u64;
    fn gi_interface_info_get_n_properties(info: u64) -> u32;
    fn gi_interface_info_get_property(info: u64, n: u32) -> u64;
    fn gi_interface_info_find_method(info: u64, name: const u8&) -> u64;
    fn gi_interface_info_find_signal(info: u64, name: const u8&) -> u64;
    fn gi_function_info_get_symbol(info: u64) -> u64;
    fn gi_signal_info_get_flags(info: u64) -> u32;
    fn gi_callable_info_get_return_type(info: u64) -> u64;
    fn gi_callable_info_get_n_args(info: u64) -> u32;
    fn gi_callable_info_get_arg(info: u64, n: u32) -> u64;
    fn gi_arg_info_get_direction(info: u64) -> i32;
    fn gi_arg_info_get_type_info(info: u64) -> u64;
    fn gi_type_info_get_tag(info: u64) -> i32;
    fn gi_type_info_get_interface(info: u64) -> u64;
    fn gi_type_tag_to_string(tag: i32) -> u64;
}

extern "gobject" {
    fn g_type_check_instance_is_a(instance: u64, iface_type: u64) -> i32;
    fn g_object_unref(obj: u64);
}

extern "glib" {
    fn g_strfreev(str_array: u64);
    fn g_error_free(err: u64);
}

let GI_REPOSITORY_LOAD_FLAG_LAZY: u32 = 1;
let G_SIGNAL_DETAILED:            u32 = 16;
let GI_DIRECTION_IN:              i32 = 0;

let GI_TYPE_TAG_VOID:      i32 = 0;
let GI_TYPE_TAG_BOOLEAN:   i32 = 1;
let GI_TYPE_TAG_INT32:     i32 = 6;
let GI_TYPE_TAG_UINT32:    i32 = 7;
let GI_TYPE_TAG_FLOAT:     i32 = 10;
let GI_TYPE_TAG_DOUBLE:    i32 = 11;
let GI_TYPE_TAG_UTF8:      i32 = 13;
let GI_TYPE_TAG_FILENAME:  i32 = 14;
let GI_TYPE_TAG_ARRAY:     i32 = 15;
let GI_TYPE_TAG_INTERFACE: i32 = 16;

// Grow-only string arena so slices stored in structs and dictionary keys stay valid.
var cg_str_arena: u8[>..] = [];

fn cg_push_arena(s: const u8[:]) -> i64 {
    let start = cg_str_arena.len;
    for b in s { cg_str_arena.push(b); }
    return start;
}

fn cg_intern(s: const u8[:]) -> const u8[:] {
    let start = cg_push_arena(s);
    return cg_str_arena[start..(start + s.len)];
}

fn cg_empty_str() -> const u8[:] {
    return cg_str_arena[0..0];
}

fn cg_to_cstr(s: const u8[:]) -> u8[>..] {
    var buf: u8[>..] = [];
    for b in s { buf.push(b); }
    buf.push(0);
    return buf;
}

fn cg_fail(msg: const u8[:]) {
    write_stderr(str("error: ", msg, "\n"));
    exit(1);
}

fn cg_read_u64_le(bytes: const u8[:], offset: i64) -> u64 {
    var v: u64 = 0;
    for i in 8 {
        v = v | ((bytes[offset + i] as u64) << ((i * 8) as u64));
    }
    return v;
}

fn cg_gerror_message(err_ptr: u64) -> u8[>..] {
    if err_ptr == 0 { return str("unknown GLib error"); }
    // GError layout on LP64: { u32 domain; i32 code; char *message; }
    let raw = ffi::bytes(err_ptr, 16);
    if raw.len < 16 { return str("unknown GLib error"); }
    let msg_ptr = cg_read_u64_le(raw, 8);
    if msg_ptr == 0 { return str("unknown GLib error"); }
    return ffi::cstr(msg_ptr);
}

// ---------------------------------------------------------------------------
// Character / identifier helpers (prefixed to avoid std.goose collisions).
// ---------------------------------------------------------------------------

fn cg_is_alpha(b: u8) -> bool {
    return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z');
}

fn cg_is_digit(b: u8) -> bool {
    return b >= '0' && b <= '9';
}

fn cg_is_alnum(b: u8) -> bool {
    return cg_is_alpha(b) || cg_is_digit(b);
}

fn cg_is_ident_char(b: u8) -> bool {
    return cg_is_alnum(b) || b == '_';
}

fn cg_upper_ascii(b: u8) -> u8 {
    if b >= 'a' && b <= 'z' { return b - 32; }
    return b;
}

fn cg_is_xml_space(b: u8) -> bool {
    return b == ' ' || b == '\t' || b == '\r' || b == '\n';
}

fn cg_strip_gtk_prefix(cls_name: const u8[:]) -> const u8[:] {
    if cls_name.len >= 3 && cls_name[0] == 'G' && cls_name[1] == 't' && cls_name[2] == 'k' {
        return cls_name[3..];
    }
    return cls_name;
}

fn cg_normalize_sig(name: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    for b in name {
        out.push(if b == '_' { '-' } else { b });
    }
    return out;
}

fn cg_sanitize_ident(name: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    for b in name {
        out.push(if cg_is_ident_char(b) { b } else { '_' });
    }
    return out;
}

fn cg_to_upper(s: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    for b in s { out.push(cg_upper_ascii(b)); }
    return out;
}

fn cg_snake_to_pascal(name: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var cap = true;
    for b in name {
        if cg_is_alnum(b) {
            if cap {
                out.push(cg_upper_ascii(b));
                cap = false;
            } else {
                out.push(b);
            }
        } else {
            cap = true;
        }
    }
    if out.len == 0 { return str("Handler"); }
    return out;
}

fn cg_has_char(s: const u8[:], ch: u8) -> bool {
    for b in s {
        if b == ch { return true; }
    }
    return false;
}

fn cg_find_char(s: const u8[:], ch: u8) -> i64 {
    for b, i in s {
        if b == ch { return i; }
    }
    return -1;
}

fn cg_find_double_colon(s: const u8[:]) -> i64 {
    if s.len < 2 { return -1; }
    for i in (s.len - 1) {
        if s[i] == ':' && s[i + 1] == ':' { return i; }
    }
    return -1;
}

fn cg_path_stem(path: const u8[:]) -> const u8[:] {
    var start: i64 = 0;
    for b, i in path {
        if b == '/' || b == '\\' { start = i + 1; }
    }
    let base = path[start..];
    var dot: i64 = -1;
    for b, i in base {
        if b == '.' { dot = i; }
    }
    if dot > 0 { return base[0..dot]; }
    return base;
}

fn cg_is_goose_keyword(name: const u8[:]) -> bool {
    let kws: const u8[:][43] = [
        "import", "namespace", "struct", "enum", "type", "fn", "thread_fn",
        "export", "simd", "recursive", "let", "var", "extern", "const", "pad",
        "reusable", "if", "else", "while", "for", "in", "loop", "block", "guard",
        "defer", "match", "return", "break", "continue", "as", "true", "false",
        "null", "self", "bool", "varint", "i8", "i16", "i32", "i64", "u8", "u16",
        "u32",
    ];
    for k in kws {
        if name == k { return true; }
    }
    if name == "u64" || name == "f32" || name == "f64" { return true; }
    return false;
}

fn cg_is_valid_goose_ident(name: const u8[:]) -> bool {
    if name.len == 0 { return false; }
    let first = name[0];
    if !cg_is_alpha(first) && first != '_' { return false; }
    for b in name {
        if !cg_is_ident_char(b) { return false; }
    }
    return !cg_is_goose_keyword(name);
}

fn cg_widget_types() -> const u8[:][29] {
    return [
        "Widget",
        "Window",
        "HeaderBar",
        "Box",
        "Grid",
        "Paned",
        "Stack",
        "StackSwitcher",
        "Revealer",
        "ScrolledWindow",
        "ListBox",
        "ListBoxRow",
        "ListView",
        "Button",
        "MenuButton",
        "CheckButton",
        "Switch",
        "Entry",
        "TextView",
        "Label",
        "Scale",
        "SpinButton",
        "ProgressBar",
        "Spinner",
        "DropDown",
        "Overlay",
        "Popover",
        "Picture",
        "Separator",
    ];
}

fn cg_is_widget_type(name: const u8[:]) -> bool {
    let wts = cg_widget_types();
    for wt in wts {
        if name == wt { return true; }
    }
    return false;
}

// ---------------------------------------------------------------------------
// Type mapping & method specification table.
// ---------------------------------------------------------------------------

struct TypeMeta {
    found:     bool,
    c_type:    const u8[:],
    g_type:    const u8[:],
    inv_ret:   const u8[:],
    is_str:    bool,
    is_widget: bool,
}

fn cg_type_meta(name: const u8[:]) -> TypeMeta {
    if name == "none" {
        return TypeMeta { found: true, c_type: "void", g_type: "", inv_ret: "", is_str: false, is_widget: false };
    }
    if name == "gboolean" {
        return TypeMeta { found: true, c_type: "bool", g_type: "bool", inv_ret: "false", is_str: false, is_widget: false };
    }
    if name == "gint" {
        return TypeMeta { found: true, c_type: "int32_t", g_type: "i32", inv_ret: "0", is_str: false, is_widget: false };
    }
    if name == "guint" {
        return TypeMeta { found: true, c_type: "uint32_t", g_type: "u32", inv_ret: "0", is_str: false, is_widget: false };
    }
    if name == "gdouble" {
        return TypeMeta { found: true, c_type: "double", g_type: "f64", inv_ret: "0.0", is_str: false, is_widget: false };
    }
    if name == "gfloat" {
        return TypeMeta { found: true, c_type: "float", g_type: "f32", inv_ret: "0.0", is_str: false, is_widget: false };
    }
    if name == "utf8" || name == "filename" {
        return TypeMeta { found: true, c_type: "gs_gtk4_bytes", g_type: "const u8[:]", inv_ret: "\"\"", is_str: true, is_widget: false };
    }
    if name == "Widget" {
        return TypeMeta { found: true, c_type: "uint32_t", g_type: "u32", inv_ret: "0", is_str: false, is_widget: true };
    }
    if name == "Orientation" || name == "Align" || name == "EllipsizeMode" || name == "WrapMode" || name == "PolicyType" {
        return TypeMeta { found: true, c_type: "int32_t", g_type: "i32", inv_ret: "0", is_str: false, is_widget: false };
    }
    return TypeMeta { found: false, c_type: "", g_type: "", inv_ret: "", is_str: false, is_widget: false };
}

struct MethodSpec {
    is_iface:      bool,
    owner_name:    const u8[:],
    m_name:        const u8[:],
    goose_name:    const u8[:],
    c_suffix:      const u8[:],
    check_macro:   const u8[:],
    cast_macro:    const u8[:],
    is_generic:    bool,
    target_struct: const u8[:],
    invalid_ret:   const u8[:],
}

fn cg_add_m(
    out:           MethodSpec[>..]&,
    is_iface:      bool,
    owner_name:    const u8[:],
    m_name:        const u8[:],
    goose_name:    const u8[:],
    c_suffix:      const u8[:],
    check_macro:   const u8[:],
    cast_macro:    const u8[:],
    is_generic:    bool,
    target_struct: const u8[:] = "",
    invalid_ret:   const u8[:] = "",
) {
    let ts = if target_struct.len > 0 { target_struct } else { owner_name };
    out.push(MethodSpec {
        is_iface:      is_iface,
        owner_name:    owner_name,
        m_name:        m_name,
        goose_name:    goose_name,
        c_suffix:      c_suffix,
        check_macro:   check_macro,
        cast_macro:    cast_macro,
        is_generic:    is_generic,
        target_struct: ts,
        invalid_ret:   invalid_ret,
    });
}

fn cg_build_methods() -> MethodSpec[>..] {
    var ms: MethodSpec[>..] = [];

    // Widget base (generic <W> UFCS in Goose, single C wrapper per method)
    cg_add_m(ms, false, "Widget", "set_visible", "set_visible", "widget_set_visible", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "get_visible", "visible", "widget_get_visible", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_sensitive", "set_sensitive", "widget_set_sensitive", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "get_sensitive", "sensitive", "widget_get_sensitive", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "grab_focus", "grab_focus", "widget_grab_focus", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "add_css_class", "add_class", "widget_add_class", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "remove_css_class", "remove_class", "widget_remove_class", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_tooltip_text", "set_tooltip", "widget_set_tooltip", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_margin_start", "set_margin_start", "widget_set_margin_start", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_margin_end", "set_margin_end", "widget_set_margin_end", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_margin_top", "set_margin_top", "widget_set_margin_top", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_margin_bottom", "set_margin_bottom", "widget_set_margin_bottom", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_hexpand", "set_hexpand", "widget_set_hexpand", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_vexpand", "set_vexpand", "widget_set_vexpand", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_size_request", "set_size_request", "widget_set_size_request", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_opacity", "set_opacity", "widget_set_opacity", "GTK_IS_WIDGET", "GTK_WIDGET", true);

    // Window
    cg_add_m(ms, false, "Window", "present", "present", "window_present", "GTK_IS_WINDOW", "GTK_WINDOW", false);
    cg_add_m(ms, false, "Window", "close", "close", "window_close", "GTK_IS_WINDOW", "GTK_WINDOW", false);
    cg_add_m(ms, false, "Window", "set_title", "set_title", "window_set_title", "GTK_IS_WINDOW", "GTK_WINDOW", false);
    cg_add_m(ms, false, "Window", "get_title", "title", "window_get_title", "GTK_IS_WINDOW", "GTK_WINDOW", false);
    cg_add_m(ms, false, "Window", "set_default_size", "set_default_size", "window_set_default_size", "GTK_IS_WINDOW", "GTK_WINDOW", false);
    cg_add_m(ms, false, "Window", "set_resizable", "set_resizable", "window_set_resizable", "GTK_IS_WINDOW", "GTK_WINDOW", false);
    cg_add_m(ms, false, "Window", "set_modal", "set_modal", "window_set_modal", "GTK_IS_WINDOW", "GTK_WINDOW", false);
    cg_add_m(ms, false, "Window", "fullscreen", "fullscreen", "window_fullscreen", "GTK_IS_WINDOW", "GTK_WINDOW", false);
    cg_add_m(ms, false, "Window", "unfullscreen", "unfullscreen", "window_unfullscreen", "GTK_IS_WINDOW", "GTK_WINDOW", false);

    // Label
    cg_add_m(ms, false, "Label", "set_text", "set_text", "label_set_text", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Label", "get_text", "text", "label_get_text", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Label", "set_markup", "set_markup", "label_set_markup", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Label", "set_wrap", "set_wrap", "label_set_wrap", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Label", "set_xalign", "set_xalign", "label_set_xalign", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Label", "set_selectable", "set_selectable", "label_set_selectable", "GTK_IS_LABEL", "GTK_LABEL", false);

    // Button
    cg_add_m(ms, false, "Button", "set_label", "set_label", "button_set_label", "GTK_IS_BUTTON", "GTK_BUTTON", false);
    cg_add_m(ms, false, "Button", "get_label", "label", "button_get_label", "GTK_IS_BUTTON", "GTK_BUTTON", false);
    cg_add_m(ms, false, "Button", "set_icon_name", "set_icon_name", "button_set_icon_name", "GTK_IS_BUTTON", "GTK_BUTTON", false);

    // CheckButton
    cg_add_m(ms, false, "CheckButton", "set_active", "set_active", "check_set_active", "GTK_IS_CHECK_BUTTON", "GTK_CHECK_BUTTON", false);
    cg_add_m(ms, false, "CheckButton", "get_active", "active", "check_get_active", "GTK_IS_CHECK_BUTTON", "GTK_CHECK_BUTTON", false);
    cg_add_m(ms, false, "CheckButton", "set_label", "set_label", "check_set_label", "GTK_IS_CHECK_BUTTON", "GTK_CHECK_BUTTON", false);
    cg_add_m(ms, false, "CheckButton", "get_label", "label", "check_get_label", "GTK_IS_CHECK_BUTTON", "GTK_CHECK_BUTTON", false);

    // Switch
    cg_add_m(ms, false, "Switch", "set_active", "set_active", "switch_set_active", "GTK_IS_SWITCH", "GTK_SWITCH", false);
    cg_add_m(ms, false, "Switch", "get_active", "active", "switch_get_active", "GTK_IS_SWITCH", "GTK_SWITCH", false);
    cg_add_m(ms, false, "Switch", "set_state", "set_state", "switch_set_state", "GTK_IS_SWITCH", "GTK_SWITCH", false);
    cg_add_m(ms, false, "Switch", "get_state", "state", "switch_get_state", "GTK_IS_SWITCH", "GTK_SWITCH", false);

    // Entry (includes GtkEditable interface methods)
    cg_add_m(ms, true, "Editable", "get_text", "text", "entry_get_text", "GTK_IS_EDITABLE", "GTK_EDITABLE", false, "Entry");
    cg_add_m(ms, true, "Editable", "set_text", "set_text", "entry_set_text", "GTK_IS_EDITABLE", "GTK_EDITABLE", false, "Entry");
    cg_add_m(ms, true, "Editable", "set_editable", "set_editable", "entry_set_editable", "GTK_IS_EDITABLE", "GTK_EDITABLE", false, "Entry");
    cg_add_m(ms, false, "Entry", "set_placeholder_text", "set_placeholder", "entry_set_placeholder", "GTK_IS_ENTRY", "GTK_ENTRY", false);
    cg_add_m(ms, false, "Entry", "set_visibility", "set_visibility", "entry_set_visibility", "GTK_IS_ENTRY", "GTK_ENTRY", false);
    cg_add_m(ms, false, "Entry", "set_max_length", "set_max_length", "entry_set_max_length", "GTK_IS_ENTRY", "GTK_ENTRY", false);

    // Scale (via GtkRange parent)
    cg_add_m(ms, false, "Range", "get_value", "value", "scale_get_value", "GTK_IS_RANGE", "GTK_RANGE", false, "Scale");
    cg_add_m(ms, false, "Range", "set_value", "set_value", "scale_set_value", "GTK_IS_RANGE", "GTK_RANGE", false, "Scale");
    cg_add_m(ms, false, "Range", "set_range", "set_range", "scale_set_range", "GTK_IS_RANGE", "GTK_RANGE", false, "Scale");

    // SpinButton
    cg_add_m(ms, false, "SpinButton", "get_value", "value", "spin_get_value", "GTK_IS_SPIN_BUTTON", "GTK_SPIN_BUTTON", false);
    cg_add_m(ms, false, "SpinButton", "set_value", "set_value", "spin_set_value", "GTK_IS_SPIN_BUTTON", "GTK_SPIN_BUTTON", false);
    cg_add_m(ms, false, "SpinButton", "get_value_as_int", "value_int", "spin_get_value_int", "GTK_IS_SPIN_BUTTON", "GTK_SPIN_BUTTON", false);
    cg_add_m(ms, false, "SpinButton", "set_range", "set_range", "spin_set_range", "GTK_IS_SPIN_BUTTON", "GTK_SPIN_BUTTON", false);
    cg_add_m(ms, false, "SpinButton", "set_increments", "set_increments", "spin_set_increments", "GTK_IS_SPIN_BUTTON", "GTK_SPIN_BUTTON", false);

    // ProgressBar
    cg_add_m(ms, false, "ProgressBar", "set_fraction", "set_fraction", "progress_set_fraction", "GTK_IS_PROGRESS_BAR", "GTK_PROGRESS_BAR", false);
    cg_add_m(ms, false, "ProgressBar", "get_fraction", "fraction", "progress_get_fraction", "GTK_IS_PROGRESS_BAR", "GTK_PROGRESS_BAR", false);
    cg_add_m(ms, false, "ProgressBar", "set_text", "set_text", "progress_set_text", "GTK_IS_PROGRESS_BAR", "GTK_PROGRESS_BAR", false);
    cg_add_m(ms, false, "ProgressBar", "set_show_text", "set_show_text", "progress_set_show_text", "GTK_IS_PROGRESS_BAR", "GTK_PROGRESS_BAR", false);
    cg_add_m(ms, false, "ProgressBar", "pulse", "pulse", "progress_pulse", "GTK_IS_PROGRESS_BAR", "GTK_PROGRESS_BAR", false);

    // Spinner
    cg_add_m(ms, false, "Spinner", "start", "start", "spinner_start", "GTK_IS_SPINNER", "GTK_SPINNER", false);
    cg_add_m(ms, false, "Spinner", "stop", "stop", "spinner_stop", "GTK_IS_SPINNER", "GTK_SPINNER", false);
    cg_add_m(ms, false, "Spinner", "set_spinning", "set_spinning", "spinner_set_spinning", "GTK_IS_SPINNER", "GTK_SPINNER", false);
    cg_add_m(ms, false, "Spinner", "get_spinning", "spinning", "spinner_get_spinning", "GTK_IS_SPINNER", "GTK_SPINNER", false);

    // DropDown
    cg_add_m(ms, false, "DropDown", "set_selected", "set_selected", "dropdown_set_selected", "GTK_IS_DROP_DOWN", "GTK_DROP_DOWN", false);
    cg_add_m(ms, false, "DropDown", "get_selected", "selected", "dropdown_get_selected", "GTK_IS_DROP_DOWN", "GTK_DROP_DOWN", false, "DropDown", "GTK_INVALID_LIST_POSITION");

    // Stack
    cg_add_m(ms, false, "Stack", "set_visible_child_name", "set_visible_child_name", "stack_set_visible_child_name", "GTK_IS_STACK", "GTK_STACK", false);
    cg_add_m(ms, false, "Stack", "get_visible_child_name", "visible_child_name", "stack_get_visible_child_name", "GTK_IS_STACK", "GTK_STACK", false);

    // Paned
    cg_add_m(ms, false, "Paned", "set_position", "set_position", "paned_set_position", "GTK_IS_PANED", "GTK_PANED", false);
    cg_add_m(ms, false, "Paned", "get_position", "position", "paned_get_position", "GTK_IS_PANED", "GTK_PANED", false);

    // Revealer
    cg_add_m(ms, false, "Revealer", "set_reveal_child", "set_reveal_child", "revealer_set_reveal_child", "GTK_IS_REVEALER", "GTK_REVEALER", false);
    cg_add_m(ms, false, "Revealer", "get_reveal_child", "reveal_child", "revealer_get_reveal_child", "GTK_IS_REVEALER", "GTK_REVEALER", false);

    // Popover
    cg_add_m(ms, false, "Popover", "popup", "popup", "popover_popup", "GTK_IS_POPOVER", "GTK_POPOVER", false);
    cg_add_m(ms, false, "Popover", "popdown", "popdown", "popover_popdown", "GTK_IS_POPOVER", "GTK_POPOVER", false);

    // Box
    cg_add_m(ms, false, "Box", "append", "append_widget", "box_append", "GTK_IS_BOX", "GTK_BOX", false);
    cg_add_m(ms, false, "Box", "remove", "remove_widget", "box_remove", "GTK_IS_BOX", "GTK_BOX", false);
    cg_add_m(ms, false, "Box", "set_spacing", "set_spacing", "box_set_spacing", "GTK_IS_BOX", "GTK_BOX", false);

    // ListBox
    cg_add_m(ms, false, "ListBox", "append", "append_widget", "listbox_append", "GTK_IS_LIST_BOX", "GTK_LIST_BOX", false);
    cg_add_m(ms, false, "ListBox", "remove", "remove_widget", "listbox_remove", "GTK_IS_LIST_BOX", "GTK_LIST_BOX", false);

    // Picture
    cg_add_m(ms, false, "Picture", "set_filename", "set_filename", "picture_set_filename", "GTK_IS_PICTURE", "GTK_PICTURE", false);
    cg_add_m(ms, false, "Picture", "set_can_shrink", "set_can_shrink", "picture_set_can_shrink", "GTK_IS_PICTURE", "GTK_PICTURE", false);

    cg_add_m(ms, false, "Widget", "get_width", "width", "widget_get_width", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "get_height", "height", "widget_get_height", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "get_mapped", "mapped", "widget_get_mapped", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "has_focus", "has_focus", "widget_has_focus", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "get_first_child", "first_child", "widget_get_first_child", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "get_next_sibling", "next_sibling", "widget_get_next_sibling", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "is_ancestor", "is_ancestor", "widget_is_ancestor", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_halign", "set_halign", "widget_set_halign", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_valign", "set_valign", "widget_set_valign", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Widget", "set_focusable", "set_focusable", "widget_set_focusable", "GTK_IS_WIDGET", "GTK_WIDGET", true);
    cg_add_m(ms, false, "Label", "set_ellipsize", "set_ellipsize", "label_set_ellipsize", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Label", "set_lines", "set_lines", "label_set_lines", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Label", "set_max_width_chars", "set_max_width_chars", "label_set_max_width_chars", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Label", "set_wrap_mode", "set_wrap_mode", "label_set_wrap_mode", "GTK_IS_LABEL", "GTK_LABEL", false);
    cg_add_m(ms, false, "Grid", "attach", "attach", "grid_attach", "GTK_IS_GRID", "GTK_GRID", false);
    cg_add_m(ms, false, "Grid", "set_column_homogeneous", "set_column_homogeneous", "grid_set_column_homogeneous", "GTK_IS_GRID", "GTK_GRID", false);
    cg_add_m(ms, false, "ScrolledWindow", "set_child", "set_child", "scrolled_window_set_child", "GTK_IS_SCROLLED_WINDOW", "GTK_SCROLLED_WINDOW", false);
    cg_add_m(ms, false, "ScrolledWindow", "set_policy", "set_policy", "scrolled_window_set_policy", "GTK_IS_SCROLLED_WINDOW", "GTK_SCROLLED_WINDOW", false);
    cg_add_m(ms, false, "ScrolledWindow", "set_propagate_natural_height", "set_propagate_natural_height", "scrolled_window_set_propagate_natural_height", "GTK_IS_SCROLLED_WINDOW", "GTK_SCROLLED_WINDOW", false);
    cg_add_m(ms, false, "ScrolledWindow", "set_max_content_height", "set_max_content_height", "scrolled_window_set_max_content_height", "GTK_IS_SCROLLED_WINDOW", "GTK_SCROLLED_WINDOW", false);
    cg_add_m(ms, false, "Button", "set_child", "set_child", "button_set_child", "GTK_IS_BUTTON", "GTK_BUTTON", false);
    cg_add_m(ms, false, "Button", "get_child", "child", "button_get_child", "GTK_IS_BUTTON", "GTK_BUTTON", false);
    cg_add_m(ms, false, "Popover", "set_child", "set_child", "popover_set_child", "GTK_IS_POPOVER", "GTK_POPOVER", false);
    cg_add_m(ms, false, "Overlay", "set_child", "set_child", "overlay_set_child", "GTK_IS_OVERLAY", "GTK_OVERLAY", false);
    cg_add_m(ms, false, "Overlay", "add_overlay", "add_overlay", "overlay_add_overlay", "GTK_IS_OVERLAY", "GTK_OVERLAY", false);
    cg_add_m(ms, false, "Overlay", "remove_overlay", "remove_overlay", "overlay_remove_overlay", "GTK_IS_OVERLAY", "GTK_OVERLAY", false);
    cg_add_m(ms, false, "Window", "set_child", "set_child", "window_set_child", "GTK_IS_WINDOW", "GTK_WINDOW", false);

    return ms;
}

// ---------------------------------------------------------------------------
// GIRepository-2.0 wrapper helpers.
// ---------------------------------------------------------------------------

struct GTypeEntry {
    ns:        const u8[:],
    name:      const u8[:],
    is_object: bool,
}

root struct RepoCtx {
    repo:       u64                          = 0,
    ty_object:  u64                          = 0,
    ty_iface:   u64                          = 0,
    ty_regtype: u64                          = 0,
    gtypes:     GTypeEntry[>..]              = [],
    gtype_idx:  dictionary<const u8[:], i64> = dictionary<const u8[:], i64> {},
}

fn gi_is_a(info: u64, gtype: u64) -> bool {
    return info != 0 && g_type_check_instance_is_a(info, gtype) != 0;
}

fn gi_info_name(info: u64) -> u8[>..] {
    return ffi::cstr(gi_base_info_get_name(info));
}

fn gi_info_ns(info: u64) -> u8[>..] {
    return ffi::cstr(gi_base_info_get_namespace(info));
}

fn gi_type_info_name(ti: u64) -> u8[>..] {
    if ti == 0 { return str("<missing>"); }
    let tag = gi_type_info_get_tag(ti);
    if tag == GI_TYPE_TAG_VOID { return str("none"); }
    if tag == GI_TYPE_TAG_BOOLEAN { return str("gboolean"); }
    if tag == GI_TYPE_TAG_INT32 { return str("gint"); }
    if tag == GI_TYPE_TAG_UINT32 { return str("guint"); }
    if tag == GI_TYPE_TAG_FLOAT { return str("gfloat"); }
    if tag == GI_TYPE_TAG_DOUBLE { return str("gdouble"); }
    if tag == GI_TYPE_TAG_UTF8 { return str("utf8"); }
    if tag == GI_TYPE_TAG_FILENAME { return str("filename"); }
    if tag == GI_TYPE_TAG_ARRAY { return str("<array>"); }
    if tag == GI_TYPE_TAG_INTERFACE {
        let iface = gi_type_info_get_interface(ti);
        if iface == 0 { return str("<unnamed>"); }
        let name = gi_info_name(iface);
        gi_base_info_unref(iface);
        return name;
    }
    return ffi::cstr(gi_type_tag_to_string(tag));
}

fn gi_open_repo(typelib_dir: const u8[:], ctx: RepoCtx&) {
    let repo = gi_repository_new();
    if repo == 0 { cg_fail("gi_repository_new failed"); }
    if typelib_dir.len > 0 {
        let dir_c = cg_to_cstr(typelib_dir);
        gi_repository_prepend_search_path(repo, dir_c[0]);
    }
    let ns_c = cg_to_cstr("Gtk");
    let ver_c = cg_to_cstr("4.0");
    var err: u64 = 0;
    let tl = gi_repository_require(repo, ns_c[0], ver_c[0], GI_REPOSITORY_LOAD_FLAG_LAZY, err);
    if tl == 0 || err != 0 {
        let msg = cg_gerror_message(err);
        if err != 0 { g_error_free(err); }
        g_object_unref(repo);
        cg_fail(str("failed to load Gtk-4.0 typelib: ", msg));
    }

    // Walk immediate dependencies recursively with LAZY so every typelib is registered
    // without dlopening libgtk-4.so or touching a display.
    var dep_queue: const u8[:][>..] = [];
    var dep_seen = dictionary<const u8[:], i64> {};
    dep_queue.push(cg_intern("Gtk"));
    dep_seen.insert(cg_intern("Gtk"), 1);
    var dq_idx: i64 = 0;
    while dq_idx < dep_queue.len {
        let qns = dep_queue[dq_idx];
        dq_idx += 1;
        let qns_c = cg_to_cstr(qns);
        var n_deps: u64 = 0;
        let dep_arr = gi_repository_get_immediate_dependencies(repo, qns_c[0], n_deps);
        if dep_arr != 0 && n_deps > 0 {
            let dep_ptrs = ffi::bytes(dep_arr, (n_deps as i64) * 8);
            for di in (n_deps as i64) {
                let dp = cg_read_u64_le(dep_ptrs, di * 8);
                if dp == 0 { continue; }
                let dep_s = ffi::cstr(dp);
                let dash = cg_find_char(dep_s, '-');
                if dash > 0 {
                    let dns = cg_intern(dep_s[0..dash]);
                    if !dep_seen.contains(dns) {
                        dep_seen.insert(dns, 1);
                        let dns_c = cg_to_cstr(dns);
                        let dver_c = cg_to_cstr(dep_s[(dash + 1)..]);
                        var derr: u64 = 0;
                        let _dtl = gi_repository_require(repo, dns_c[0], dver_c[0], GI_REPOSITORY_LOAD_FLAG_LAZY, derr);
                        if derr != 0 { g_error_free(derr); }
                        dep_queue.push(dns);
                    }
                }
            }
            g_strfreev(dep_arr);
        }
    }

    ctx.repo = repo;
    ctx.ty_object = gi_object_info_get_type();
    ctx.ty_iface = gi_interface_info_get_type();
    ctx.ty_regtype = gi_registered_type_info_get_type();

    // Index all GType names across loaded namespaces (Gtk, Gdk, Gsk, Gio, GObject, ...).
    var n_ns: u64 = 0;
    let ns_arr = gi_repository_get_loaded_namespaces(repo, n_ns);
    if ns_arr != 0 && n_ns > 0 {
        let ptr_bytes = ffi::bytes(ns_arr, (n_ns as i64) * 8);
        for i in (n_ns as i64) {
            let nsp = cg_read_u64_le(ptr_bytes, i * 8);
            if nsp == 0 { continue; }
            let loaded_ns = ffi::cstr(nsp);
            let lns_c = cg_to_cstr(loaded_ns);
            let n_infos = gi_repository_get_n_infos(repo, lns_c[0]);
            for j in (n_infos as i64) {
                let info = gi_repository_get_info(repo, lns_c[0], j as u32);
                if info == 0 { continue; }
                let is_obj = gi_is_a(info, ctx.ty_object);
                let is_if = !is_obj && gi_is_a(info, ctx.ty_iface);
                if is_obj || is_if {
                    if gi_is_a(info, ctx.ty_regtype) {
                        let gtn_ptr = gi_registered_type_info_get_type_name(info);
                        if gtn_ptr != 0 {
                            let gtn = cg_intern(ffi::cstr(gtn_ptr));
                            let entry_ns = cg_intern(gi_info_ns(info));
                            let entry_name = cg_intern(gi_info_name(info));
                            let idx = ctx.gtypes.len;
                            ctx.gtypes.push(GTypeEntry { ns: entry_ns, name: entry_name, is_object: is_obj });
                            ctx.gtype_idx.insert(gtn, idx);
                        }
                    }
                }
                gi_base_info_unref(info);
            }
        }
        g_strfreev(ns_arr);
    }
}

fn gi_find(ctx: RepoCtx&, ns: const u8[:], name: const u8[:]) -> u64 {
    let ns_c = cg_to_cstr(ns);
    let name_c = cg_to_cstr(name);
    return gi_repository_find_by_name(ctx.repo, ns_c[0], name_c[0]);
}

// ---------------------------------------------------------------------------
// `api` subcommand.
// ---------------------------------------------------------------------------

struct ResolvedParam {
    name:  const u8[:],
    ptype: const u8[:],
}

struct ResolvedMethod {
    target_struct: const u8[:],
    goose_name:    const u8[:],
    c_fn:          const u8[:],
    c_suffix:      const u8[:],
    c_ident:       const u8[:],
    check_macro:   const u8[:],
    cast_macro:    const u8[:],
    is_generic:    bool,
    ret_type:      const u8[:],
    invalid_ret:   const u8[:],
    param_start:   i64,
    param_len:     i64,
}

fn cmd_api(typelib_dir: const u8[:], out_c: const u8[:], out_goose: const u8[:]) {
    if out_c.len == 0 || out_goose.len == 0 {
        cg_fail("api requires --out-c and --out-goose");
    }

    var ctx = RepoCtx { .. };
    gi_open_repo(typelib_dir, ctx);
    defer { if ctx.repo != 0 { g_object_unref(ctx.repo); } };

    let wts = cg_widget_types();
    for wt in wts {
        let info = gi_find(ctx, "Gtk", wt);
        if info == 0 || !gi_is_a(info, ctx.ty_object) {
            if info != 0 { gi_base_info_unref(info); }
            cg_fail(str("widget class 'Gtk.", wt, "' not found in typelib"));
        }
        gi_base_info_unref(info);
    }

    let specs = cg_build_methods();
    var all_params: ResolvedParam[>..]  = [];
    var resolved:   ResolvedMethod[>..] = [];

    for sp in specs {
        let owner = gi_find(ctx, "Gtk", sp.owner_name);
        let want_ok = if sp.is_iface { gi_is_a(owner, ctx.ty_iface) } else { gi_is_a(owner, ctx.ty_object) };
        if !want_ok {
            if owner != 0 { gi_base_info_unref(owner); }
            let kind_s = if sp.is_iface { "interface" } else { "class" };
            cg_fail(str("GIR ", kind_s, " 'Gtk.", sp.owner_name, "' not found"));
        }

        let m_name_c = cg_to_cstr(sp.m_name);
        let method = if sp.is_iface {
            gi_interface_info_find_method(owner, m_name_c[0])
        } else {
            gi_object_info_find_method(owner, m_name_c[0])
        };
        gi_base_info_unref(owner);
        if method == 0 {
            cg_fail(str("GIR method '", sp.owner_name, "::", sp.m_name, "' not found"));
        }

        let sym_ptr = gi_function_info_get_symbol(method);
        if sym_ptr == 0 {
            gi_base_info_unref(method);
            cg_fail(str("Missing C symbol on ", sp.owner_name, "::", sp.m_name));
        }
        let c_ident = cg_intern(ffi::cstr(sym_ptr));

        let rti = gi_callable_info_get_return_type(method);
        let ret_type = cg_intern(gi_type_info_name(rti));
        if rti != 0 { gi_base_info_unref(rti); }
        let ret_meta = cg_type_meta(ret_type);
        if !ret_meta.found && !cg_is_widget_type(ret_type) {
            gi_base_info_unref(method);
            cg_fail(str("Unsupported return type '", ret_type, "' on ", sp.owner_name, "::", sp.m_name));
        }

        let pstart = all_params.len;
        let nargs = gi_callable_info_get_n_args(method);
        for ai in (nargs as i64) {
            let arg = gi_callable_info_get_arg(method, ai as u32);
            if arg == 0 { continue; }
            var pname = gi_info_name(arg);
            if pname == "str" { pname = str("text"); }
            if pname == "type" { pname = str("kind"); }
            let dir = gi_arg_info_get_direction(arg);
            if dir != GI_DIRECTION_IN {
                gi_base_info_unref(arg);
                gi_base_info_unref(method);
                cg_fail(str("Unsupported non-in param '", pname, "' on ", sp.owner_name, "::", sp.m_name));
            }
            let pti = gi_arg_info_get_type_info(arg);
            let ptype = cg_intern(gi_type_info_name(pti));
            if pti != 0 { gi_base_info_unref(pti); }
            gi_base_info_unref(arg);
            if !cg_type_meta(ptype).found {
                gi_base_info_unref(method);
                cg_fail(str("Unsupported param type '", ptype, "' for '", pname, "' on ", sp.owner_name, "::", sp.m_name));
            }
            all_params.push(ResolvedParam { name: cg_intern(pname), ptype: ptype });
        }
        gi_base_info_unref(method);

        let inv = if sp.invalid_ret.len > 0 { sp.invalid_ret } else { ret_meta.inv_ret };
        resolved.push(ResolvedMethod {
            target_struct: sp.target_struct,
            goose_name:    sp.goose_name,
            c_fn:          cg_intern(str("gs_gtk4_", sp.c_suffix)),
            c_suffix:      sp.c_suffix,
            c_ident:       c_ident,
            check_macro:   sp.check_macro,
            cast_macro:    sp.cast_macro,
            is_generic:    sp.is_generic,
            ret_type:      ret_type,
            invalid_ret:   inv,
            param_start:   pstart,
            param_len:     all_params.len - pstart,
        });
    }

    // Emit C file.
    var c_out: u8[>..] = [];
    format(c_out, "/* AUTO-GENERATED by tools/gtk_codegen.goose api from Gtk-4.0.typelib. Do not edit manually. */\n");
    format(c_out, "#include \"gtk4_internal.h\"\n\n");

    for m, mi in resolved {
        let rm = cg_type_meta(m.ret_type);
        let ret_is_str = m.ret_type == "utf8" || m.ret_type == "filename";
        let c_ret = if m.ret_type == "none" || ret_is_str { "void" } else { rm.c_type };
        let ret_fail = if m.ret_type == "none" || ret_is_str { str("return;") } else { str("return ", m.invalid_ret, ";") };

        format(c_out, c_ret, " ", m.c_fn, "(uint32_t id");
        for i in m.param_len {
            let p = all_params[m.param_start + i];
            format(c_out, ", ", cg_type_meta(p.ptype).c_type, " ", p.name);
        }
        if ret_is_str { format(c_out, ", gs_rref out"); }
        format(c_out, ") {\n");
        format(c_out, "    GObject *obj = gs_gtk4_resolve_obj(id);\n");
        format(c_out, "    if (!obj || !", m.check_macro, "(obj)) ", ret_fail, "\n");

        for i in m.param_len {
            let p = all_params[m.param_start + i];
            if p.ptype == "Widget" {
                format(c_out, "    GObject *c_", p.name, " = gs_gtk4_resolve_obj(", p.name, ");\n");
                format(c_out, "    if (!c_", p.name, " || !GTK_IS_WIDGET(c_", p.name, ")) ", ret_fail, "\n");
            }
        }
        for i in m.param_len {
            let p = all_params[m.param_start + i];
            if p.ptype == "utf8" || p.ptype == "filename" {
                format(c_out, "    char *c_", p.name, " = gs_gtk4_dup_cstr(", p.name, ");\n");
                format(c_out, "    if (!c_", p.name, ") ", ret_fail, "\n");
            }
        }

        var call: u8[>..] = [];
        format(call, m.c_ident, "(", m.cast_macro, "(obj)");
        for i in m.param_len {
            let p = all_params[m.param_start + i];
            format(call, ", ");
            if p.ptype == "utf8" || p.ptype == "filename" {
                format(call, "c_", p.name);
            } else if p.ptype == "Widget" {
                format(call, "GTK_WIDGET(c_", p.name, ")");
            } else if p.ptype == "Align" {
                format(call, "(GtkAlign)", p.name);
            } else if p.ptype == "EllipsizeMode" {
                format(call, "(PangoEllipsizeMode)", p.name);
            } else if p.ptype == "WrapMode" {
                format(call, "(PangoWrapMode)", p.name);
            } else if p.ptype == "PolicyType" {
                format(call, "(GtkPolicyType)", p.name);
            } else if p.ptype == "Orientation" {
                format(call, "(", p.name, " == 1 ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL)");
            } else if p.ptype == "gboolean" {
                format(call, p.name, " ? TRUE : FALSE");
            } else {
                format(call, p.name);
            }
        }
        format(call, ")");

        if m.ret_type == "none" {
            format(c_out, "    ", call, ";\n");
        } else if ret_is_str {
            format(c_out, "    const char *res = ", call, ";\n");
            format(c_out, "    gs_gtk4_append_cstr(out, res);\n");
        } else if m.ret_type == "Widget" {
            format(c_out, "    uint32_t res = gs_gtk4_borrow_widget(", call, ");\n");
        } else if m.ret_type == "gboolean" {
            format(c_out, "    ", c_ret, " res = ", call, " ? true : false;\n");
        } else {
            format(c_out, "    ", c_ret, " res = (", c_ret, ")", call, ";\n");
        }

        for i in m.param_len {
            let p = all_params[m.param_start + i];
            if p.ptype == "utf8" || p.ptype == "filename" {
                format(c_out, "    free(c_", p.name, ");\n");
            }
        }

        if m.ret_type != "none" && !ret_is_str {
            format(c_out, "    return res;\n");
        }
        format(c_out, if mi + 1 < resolved.len { "}\n\n" } else { "}\n" });
    }

    if !write_file_atomic(out_c, c_out) {
        cg_fail(str("failed to write ", out_c));
    }

    // Emit Goose file.
    var g_out: u8[>..] = [];
    format(g_out, "// AUTO-GENERATED by tools/gtk_codegen.goose api from Gtk-4.0.typelib. Do not edit manually.\n");
    format(g_out, "namespace gtk4;\n\n");
    format(g_out, "let ORIENTATION_HORIZONTAL: i32 = 0;\n");
    format(g_out, "let ORIENTATION_VERTICAL:   i32 = 1;\n\n");

    for wt in wts {
        format(g_out, "struct ", wt, " { widget_id: u32 }\n");
    }
    format(g_out, "\n");

    for m in resolved {
        let rm = cg_type_meta(m.ret_type);
        let ret_is_str = m.ret_type == "utf8" || m.ret_type == "filename";
        format(g_out, "extern fn raw_", m.c_suffix, "(id: u32");
        for i in m.param_len {
            let p = all_params[m.param_start + i];
            format(g_out, ", ", p.name, ": ", cg_type_meta(p.ptype).g_type);
        }
        if ret_is_str { format(g_out, ", out: u8[>..]&"); }
        if m.ret_type == "none" || ret_is_str {
            format(g_out, ") = \"", m.c_fn, "\";\n");
        } else {
            format(g_out, ") -> ", rm.g_type, " = \"", m.c_fn, "\";\n");
        }
    }
    format(g_out, "\n");

    format(g_out, "extern fn raw_widget_is_valid(id: u32) -> bool = \"gs_gtk4_widget_is_valid\";\n");
    format(g_out, "extern fn raw_widget_release(id: u32) = \"gs_gtk4_widget_release\";\n\n");
    format(g_out, "fn is_valid<W>(w: W) -> bool {\n    return raw_widget_is_valid(w.widget_id);\n}\n\n");
    format(g_out, "fn release_widget<W>(w: W) {\n    raw_widget_release(w.widget_id);\n}\n\n");
    format(g_out, "fn as_widget<W>(w: W) -> Widget {\n    return Widget { widget_id: w.widget_id };\n}\n\n");

    for m, mi in resolved {
        let rm = cg_type_meta(m.ret_type);
        let ret_is_str = m.ret_type == "utf8" || m.ret_type == "filename";
        if m.is_generic {
            format(g_out, "fn ", m.goose_name, "<W>(w: W");
        } else {
            format(g_out, "fn ", m.goose_name, "(w: ", m.target_struct);
        }
        for i in m.param_len {
            let p = all_params[m.param_start + i];
            if p.ptype == "Widget" {
                format(g_out, ", ", p.name, ": Widget");
            } else {
                format(g_out, ", ", p.name, ": ", cg_type_meta(p.ptype).g_type);
            }
        }
        format(g_out, ")");

        var call: u8[>..] = [];
        format(call, "raw_", m.c_suffix, "(w.widget_id");
        for i in m.param_len {
            let p = all_params[m.param_start + i];
            if p.ptype == "Widget" {
                format(call, ", ", p.name, ".widget_id");
            } else {
                format(call, ", ", p.name);
            }
        }

        let tail = if mi + 1 < resolved.len { "}\n\n" } else { "}\n" };
        if m.ret_type == "none" {
            format(g_out, " {\n    ", call, ");\n", tail);
        } else if ret_is_str {
            format(g_out, " -> u8[>..] {\n    var out: u8[>..] = [];\n    ", call, ", out);\n    return out;\n", tail);
        } else {
            if m.ret_type == "Widget" {
                format(g_out, " -> Widget {\n    return Widget { widget_id: ", call, ") };\n", tail);
            } else {
                format(g_out, " -> ", rm.g_type, " {\n    return ", call, ");\n", tail);
            }
        }
    }

    if !write_file_atomic(out_goose, g_out) {
        cg_fail(str("failed to write ", out_goose));
    }

    print("gtk_codegen api: wrote ", out_c, " and ", out_goose, " (", wts.len, " widgets, ", resolved.len, " methods)");
}

// ---------------------------------------------------------------------------
// Minimal streaming XML parser for GTK4 .ui files.
// ---------------------------------------------------------------------------

struct XmlAttr {
    name:  const u8[:],
    value: const u8[:],
}

fn xml_append_utf8(out: u8[>..]&, cp: u32) {
    if cp <= 127 {
        out.push(cp as! u8);
    } else if cp <= 2047 {
        out.push((192 | (cp >> 6)) as! u8);
        out.push((128 | (cp & 63)) as! u8);
    } else if cp <= 65535 {
        out.push((224 | (cp >> 12)) as! u8);
        out.push((128 | ((cp >> 6) & 63)) as! u8);
        out.push((128 | (cp & 63)) as! u8);
    } else if cp <= 1114111 {
        out.push((240 | (cp >> 18)) as! u8);
        out.push((128 | ((cp >> 12) & 63)) as! u8);
        out.push((128 | ((cp >> 6) & 63)) as! u8);
        out.push((128 | (cp & 63)) as! u8);
    } else {
        out.push('?');
    }
}

fn xml_decode_entities(raw: const u8[:]) -> const u8[:] {
    if !cg_has_char(raw, '&') { return cg_intern(raw); }
    var out: u8[>..] = [];
    var i:   i64     = 0;
    while i < raw.len {
        if raw[i] != '&' {
            out.push(raw[i]);
            i += 1;
            continue;
        }
        var semi: i64 = i + 1;
        while semi < raw.len && raw[semi] != ';' { semi += 1; }
        if semi >= raw.len {
            out.push('&');
            i += 1;
            continue;
        }
        let ent = raw[(i + 1)..semi];
        if ent == "amp" {
            out.push('&');
        } else if ent == "lt" {
            out.push('<');
        } else if ent == "gt" {
            out.push('>');
        } else if ent == "quot" {
            out.push('"');
        } else if ent == "apos" {
            out.push('\'');
        } else if ent.len >= 2 && ent[0] == '#' {
            var cp: u32 = 0;
            var ok = true;
            if ent.len >= 3 && (ent[1] == 'x' || ent[1] == 'X') {
                for j in 2..ent.len {
                    let c = ent[j];
                    if c >= '0' && c <= '9' {
                        cp = cp * 16 + (c - '0');
                    } else if c >= 'a' && c <= 'f' {
                        cp = cp * 16 + (c - 'a' + 10);
                    } else if c >= 'A' && c <= 'F' {
                        cp = cp * 16 + (c - 'A' + 10);
                    } else {
                        ok = false;
                        break;
                    }
                }
            } else {
                for j in 1..ent.len {
                    let c = ent[j];
                    if c >= '0' && c <= '9' {
                        cp = cp * 10 + (c - '0');
                    } else {
                        ok = false;
                        break;
                    }
                }
            }
            if ok {
                xml_append_utf8(out, cp);
            } else {
                for j in i..(semi + 1) { out.push(raw[j]); }
            }
        } else {
            for j in i..(semi + 1) { out.push(raw[j]); }
        }
        i = semi + 1;
    }
    return cg_intern(out);
}

fn xml_attr_get(attrs: const XmlAttr[:], name: const u8[:]) -> const u8[:] {
    for a in attrs {
        if a.name == name { return cg_intern(a.value); }
    }
    return cg_empty_str();
}

fn xml_starts_with(data: const u8[:], pos: i64, prefix: const u8[:]) -> bool {
    if pos + prefix.len > data.len { return false; }
    for i in prefix.len {
        if data[pos + i] != prefix[i] { return false; }
    }
    return true;
}

fn xml_find_bytes(data: const u8[:], pos: i64, needle: const u8[:]) -> i64 {
    if needle.len == 0 { return pos; }
    if pos + needle.len > data.len { return -1; }
    var i = pos;
    let limit = data.len - needle.len;
    while i <= limit {
        var matched = true;
        for j in needle.len {
            if data[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return i; }
        i += 1;
    }
    return -1;
}

// ---------------------------------------------------------------------------
// `ui` subcommand validation & emission.
// ---------------------------------------------------------------------------

struct NamedObj {
    oid:       const u8[:],
    short_cls: const u8[:],
}

struct HandlerInfo {
    name:    const u8[:],
    payload: const u8[:],
}

struct ClassRef {
    ns:        const u8[:],
    name:      const u8[:],
    is_object: bool,
}

fn ui_resolve_class(ctx: RepoCtx&, cls_name: const u8[:]) -> ClassRef, bool {
    let g_opt = ctx.gtype_idx.get(cls_name);
    guard g_opt != null else {
        // Fallback checks below.
        let dot = cg_find_char(cls_name, '.');
        if dot > 0 {
            let ns = cg_intern(cls_name[0..dot]);
            let nm = cg_intern(cls_name[(dot + 1)..]);
            let info = gi_find(ctx, ns, nm);
            if info != 0 && gi_is_a(info, ctx.ty_object) {
                gi_base_info_unref(info);
                return ClassRef { ns: ns, name: nm, is_object: true }, true;
            }
            if info != 0 { gi_base_info_unref(info); }
        }
        let short_name = cg_intern(cg_strip_gtk_prefix(cls_name));
        let info1 = gi_find(ctx, "Gtk", short_name);
        if info1 != 0 && gi_is_a(info1, ctx.ty_object) {
            gi_base_info_unref(info1);
            return ClassRef { ns: "Gtk", name: short_name, is_object: true }, true;
        }
        if info1 != 0 { gi_base_info_unref(info1); }
        let info2 = gi_find(ctx, "Gtk", cls_name);
        if info2 != 0 && gi_is_a(info2, ctx.ty_object) {
            gi_base_info_unref(info2);
            return ClassRef { ns: "Gtk", name: cg_intern(cls_name), is_object: true }, true;
        }
        if info2 != 0 { gi_base_info_unref(info2); }
        return ClassRef { ns: "", name: "", is_object: false }, false;
    };
    let idx: i64 = g_opt;
    let entry = ctx.gtypes[idx];
    if entry.is_object {
        return ClassRef { ns: entry.ns, name: entry.name, is_object: true }, true;
    }
    return ClassRef { ns: "", name: "", is_object: false }, false;
}

fn ui_collect_hierarchy(ctx: RepoCtx&, root: ClassRef) -> ClassRef[>..] {
    var out:   ClassRef[>..] = [];
    var stack: ClassRef[>..] = [];
    var seen = dictionary<const u8[:], i64> {};
    stack.push(root);

    while stack.len > 0 {
        let cur = stack[stack.len - 1];
        stack.pop();
        let key = cg_intern(str(cur.ns, ".", cur.name));
        if seen.contains(key) { continue; }
        seen.insert(key, 1);

        let info = gi_find(ctx, cur.ns, cur.name);
        if info == 0 { continue; }
        out.push(cur);

        if cur.is_object && gi_is_a(info, ctx.ty_object) {
            // Push parent first so interfaces are visited before parent (matching gtk_codegen.py).
            let parent = gi_object_info_get_parent(info);
            if parent != 0 {
                stack.push(ClassRef {
                    ns:        cg_intern(gi_info_ns(parent)),
                    name:      cg_intern(gi_info_name(parent)),
                    is_object: true,
                });
                gi_base_info_unref(parent);
            }
            let nif = gi_object_info_get_n_interfaces(info);
            var i: i64 = (nif as i64) - 1;
            while i >= 0 {
                let ifc = gi_object_info_get_interface(info, i as u32);
                if ifc != 0 {
                    stack.push(ClassRef {
                        ns:        cg_intern(gi_info_ns(ifc)),
                        name:      cg_intern(gi_info_name(ifc)),
                        is_object: false,
                    });
                    gi_base_info_unref(ifc);
                }
                i -= 1;
            }
        } else if !cur.is_object && gi_is_a(info, ctx.ty_iface) {
            let npre = gi_interface_info_get_n_prerequisites(info);
            var i: i64 = (npre as i64) - 1;
            while i >= 0 {
                let pre = gi_interface_info_get_prerequisite(info, i as u32);
                if pre != 0 {
                    let pre_is_obj = gi_is_a(pre, ctx.ty_object);
                    let pre_is_if = !pre_is_obj && gi_is_a(pre, ctx.ty_iface);
                    if pre_is_obj || pre_is_if {
                        stack.push(ClassRef {
                            ns:        cg_intern(gi_info_ns(pre)),
                            name:      cg_intern(gi_info_name(pre)),
                            is_object: pre_is_obj,
                        });
                    }
                    gi_base_info_unref(pre);
                }
                i -= 1;
            }
        }
        gi_base_info_unref(info);
    }

    return out;
}

fn ui_has_property(ctx: RepoCtx&, visited: const ClassRef[:], prop_norm: const u8[:]) -> bool {
    for cr in visited {
        let info = gi_find(ctx, cr.ns, cr.name);
        if info == 0 { continue; }
        if cr.is_object && gi_is_a(info, ctx.ty_object) {
            let n = gi_object_info_get_n_properties(info);
            for i in (n as i64) {
                let p = gi_object_info_get_property(info, i as u32);
                if p == 0 { continue; }
                let pn = cg_normalize_sig(gi_info_name(p));
                gi_base_info_unref(p);
                if pn == prop_norm {
                    gi_base_info_unref(info);
                    return true;
                }
            }
        } else if !cr.is_object && gi_is_a(info, ctx.ty_iface) {
            let n = gi_interface_info_get_n_properties(info);
            for i in (n as i64) {
                let p = gi_interface_info_get_property(info, i as u32);
                if p == 0 { continue; }
                let pn = cg_normalize_sig(gi_info_name(p));
                gi_base_info_unref(p);
                if pn == prop_norm {
                    gi_base_info_unref(info);
                    return true;
                }
            }
        }
        gi_base_info_unref(info);
    }
    return false;
}

fn ui_find_signal(ctx: RepoCtx&, visited: const ClassRef[:], sig_norm: const u8[:]) -> bool, u8[>..], bool {
    let sig_c = cg_to_cstr(sig_norm);
    for cr in visited {
        let info = gi_find(ctx, cr.ns, cr.name);
        if info == 0 { continue; }
        let sig = if cr.is_object && gi_is_a(info, ctx.ty_object) {
            gi_object_info_find_signal(info, sig_c[0])
        } else if !cr.is_object && gi_is_a(info, ctx.ty_iface) {
            gi_interface_info_find_signal(info, sig_c[0])
        } else {
            0 as u64
        };
        gi_base_info_unref(info);
        if sig != 0 {
            let flags = gi_signal_info_get_flags(sig);
            let detailed = (flags & G_SIGNAL_DETAILED) != 0;
            let rti = gi_callable_info_get_return_type(sig);
            let ret_type = gi_type_info_name(rti);
            if rti != 0 { gi_base_info_unref(rti); }
            gi_base_info_unref(sig);
            return true, ret_type, detailed;
        }
    }
    return false, str(""), false;
}

fn ui_resolve_signal(ctx: RepoCtx&, cls_name: const u8[:], raw_sig: const u8[:]) -> bool, u8[>..], u8[>..] {
    let root, ok = ui_resolve_class(ctx, cls_name);
    if !ok {
        return false, str(""), str("Unknown GTK/GObject class '", cls_name, "' in GIR");
    }
    let visited = ui_collect_hierarchy(ctx, root);

    // Split on "::" BEFORE normalizing "_" -> "-" so noncanonical notify:: details are rejected.
    let dc = cg_find_double_colon(raw_sig);
    if dc >= 0 {
        let raw_base = raw_sig[0..dc];
        let detail = raw_sig[(dc + 2)..];
        let base_sig = cg_normalize_sig(raw_base);
        if detail.len == 0 {
            return false, str(""), str("Empty signal detail in '", cls_name, "::", raw_sig, "'");
        }
        if base_sig == "notify" {
            if cg_has_char(detail, '_') {
                let suggested = cg_normalize_sig(detail);
                return false, str(""), str("Noncanonical property detail '", detail, "' in '", cls_name, "::", raw_sig, "'; use hyphens (e.g. '", suggested, "')");
            }
            if ui_has_property(ctx, visited, detail) {
                return true, str("none"), str("");
            }
            return false, str(""), str("Unknown property '", detail, "' for '", cls_name, "::", raw_sig, "'");
        }
        let found, ret_type, detailed = ui_find_signal(ctx, visited, base_sig);
        if found {
            if !detailed {
                return false, str(""), str("Signal '", base_sig, "' on class '", cls_name, "' does not support detail '::", detail, "'");
            }
            return true, ret_type, str("");
        }
        return false, str(""), str("Unknown detailed signal '", raw_sig, "' on class '", cls_name, "'");
    }

    let norm_sig = cg_normalize_sig(raw_sig);
    let found, ret_type, _detailed = ui_find_signal(ctx, visited, norm_sig);
    if found {
        return true, ret_type, str("");
    }
    return false, str(""), str("Unknown signal '", norm_sig, "' on class '", cls_name, "'");
}

fn ui_infer_payload_kind(cls_name: const u8[:], sig_name: const u8[:]) -> const u8[:] {
    let norm_cls = cg_strip_gtk_prefix(cls_name);
    let dc = cg_find_double_colon(sig_name);
    let norm_sig = if dc >= 0 {
        str(cg_normalize_sig(sig_name[0..dc]), "::", sig_name[(dc + 2)..])
    } else {
        cg_normalize_sig(sig_name)
    };
    if norm_cls == "CheckButton" && norm_sig == "toggled" { return "bool"; }
    if norm_cls == "Switch" && (norm_sig == "state-set" || norm_sig == "notify::active") { return "bool"; }
    if (norm_cls == "Scale" || norm_cls == "Range" || norm_cls == "SpinButton") && norm_sig == "value-changed" { return "f64"; }
    if norm_cls == "DropDown" && norm_sig == "notify::selected" { return "i32"; }
    if norm_cls == "ListView" && norm_sig == "activate" { return "i32"; }
    return "none";
}

fn ui_validate_xml(
    ctx:      RepoCtx&,
    xml_data: const u8[:],
    objects:  NamedObj[>..]&,
    handlers: HandlerInfo[>..]&,
    errors:   const u8[:][>..]&,
) {
    var seen_ids = dictionary<const u8[:], i64> {};
    var handler_idx = dictionary<const u8[:], i64> {};
    // Parallel stacks of open XML element names and the enclosing <object class="..."> at each depth.
    var tag_stack: const u8[:][>..] = [];
    var cls_stack: const u8[:][>..] = [];
    var attrs:     XmlAttr[>..]     = [];
    cls_stack.push(cg_empty_str());

    var pos: i64 = 0;
    while pos < xml_data.len {
        let lt = xml_find_bytes(xml_data, pos, "<");
        if lt < 0 { break; }
        pos = lt;

        if xml_starts_with(xml_data, pos, "<!--") {
            let end = xml_find_bytes(xml_data, pos + 4, "-->");
            if end < 0 {
                errors.push(cg_intern("Malformed XML: unterminated comment"));
                return;
            }
            pos = end + 3;
            continue;
        }
        if xml_starts_with(xml_data, pos, "<?") {
            let end = xml_find_bytes(xml_data, pos + 2, "?>");
            if end < 0 {
                errors.push(cg_intern("Malformed XML: unterminated processing instruction"));
                return;
            }
            pos = end + 2;
            continue;
        }
        if xml_starts_with(xml_data, pos, "<![CDATA[") {
            let end = xml_find_bytes(xml_data, pos + 9, "]]>");
            if end < 0 {
                errors.push(cg_intern("Malformed XML: unterminated CDATA section"));
                return;
            }
            pos = end + 3;
            continue;
        }
        if xml_starts_with(xml_data, pos, "<!") {
            let end = xml_find_bytes(xml_data, pos + 2, ">");
            if end < 0 {
                errors.push(cg_intern("Malformed XML: unterminated declaration"));
                return;
            }
            pos = end + 1;
            continue;
        }
        if xml_starts_with(xml_data, pos, "</") {
            pos += 2;
            while pos < xml_data.len && cg_is_xml_space(xml_data[pos]) { pos += 1; }
            let nstart = pos;
            while pos < xml_data.len && !cg_is_xml_space(xml_data[pos]) && xml_data[pos] != '>' { pos += 1; }
            let cname = xml_data[nstart..pos];
            let gt = xml_find_bytes(xml_data, pos, ">");
            if gt < 0 {
                errors.push(cg_intern(str("Malformed XML: unterminated closing tag </", cname)));
                return;
            }
            if tag_stack.len == 0 {
                errors.push(cg_intern(str("Malformed XML: unexpected closing tag </", cname, ">")));
                return;
            }
            let expected = tag_stack[tag_stack.len - 1];
            if expected != cname {
                errors.push(cg_intern(str("Malformed XML: mismatched closing tag </", cname, ">, expected </", expected, ">")));
                return;
            }
            tag_stack.pop();
            cls_stack.pop();
            pos = gt + 1;
            continue;
        }

        // Opening or self-closing tag.
        pos += 1;
        let tstart = pos;
        while pos < xml_data.len && !cg_is_xml_space(xml_data[pos]) && xml_data[pos] != '>' && xml_data[pos] != '/' {
            pos += 1;
        }
        if pos == tstart {
            errors.push(cg_intern("Malformed XML: empty tag name"));
            return;
        }
        let tag_name = cg_intern(xml_data[tstart..pos]);

        attrs.clear();
        var self_close = false;
        loop {
            while pos < xml_data.len && cg_is_xml_space(xml_data[pos]) { pos += 1; }
            if pos >= xml_data.len {
                errors.push(cg_intern(str("Malformed XML: unterminated tag <", tag_name)));
                return;
            }
            if xml_data[pos] == '>' {
                pos += 1;
                break;
            }
            if xml_data[pos] == '/' {
                pos += 1;
                if pos >= xml_data.len || xml_data[pos] != '>' {
                    errors.push(cg_intern(str("Malformed XML: expected '>' after '/' in <", tag_name)));
                    return;
                }
                self_close = true;
                pos += 1;
                break;
            }
            let astart = pos;
            while pos < xml_data.len && !cg_is_xml_space(xml_data[pos]) && xml_data[pos] != '=' && xml_data[pos] != '>' && xml_data[pos] != '/' {
                pos += 1;
            }
            let aname = cg_intern(xml_data[astart..pos]);
            while pos < xml_data.len && cg_is_xml_space(xml_data[pos]) { pos += 1; }
            if pos >= xml_data.len || xml_data[pos] != '=' {
                errors.push(cg_intern(str("Malformed XML: expected '=' after attribute '", aname, "' in <", tag_name, ">")));
                return;
            }
            pos += 1;
            while pos < xml_data.len && cg_is_xml_space(xml_data[pos]) { pos += 1; }
            if pos >= xml_data.len || (xml_data[pos] != '"' && xml_data[pos] != '\'') {
                errors.push(cg_intern(str("Malformed XML: expected quoted value for attribute '", aname, "' in <", tag_name, ">")));
                return;
            }
            let quote = xml_data[pos];
            pos += 1;
            let vstart = pos;
            while pos < xml_data.len && xml_data[pos] != quote { pos += 1; }
            if pos >= xml_data.len {
                errors.push(cg_intern(str("Malformed XML: unterminated attribute value for '", aname, "'")));
                return;
            }
            let aval = xml_decode_entities(xml_data[vstart..pos]);
            pos += 1;
            attrs.push(XmlAttr { name: aname, value: aval });
        }

        let cur_cls = cls_stack[cls_stack.len - 1];
        var next_cls = cur_cls;
        if tag_name == "object" {
            let cls = xml_attr_get(attrs, "class");
            let oid = xml_attr_get(attrs, "id");
            if oid.len > 0 {
                if seen_ids.contains(oid) {
                    errors.push(cg_intern(str("Duplicate object id '", oid, "'")));
                } else {
                    seen_ids.insert(oid, 1);
                    objects.push(NamedObj { oid: oid, short_cls: cg_intern(cg_strip_gtk_prefix(cls)) });
                }
            }
            if !self_close {
                next_cls = cls;
            }
        } else if tag_name == "signal" && cur_cls.len > 0 {
            let sname = xml_attr_get(attrs, "name");
            let handler = xml_attr_get(attrs, "handler");
            if sname.len == 0 || handler.len == 0 {
                errors.push(cg_intern(str("<signal> on '", cur_cls, "' missing name or handler attribute")));
            } else {
                let found, ret_type, err_msg = ui_resolve_signal(ctx, cur_cls, sname);
                if !found {
                    errors.push(cg_intern(err_msg));
                } else if ret_type != "none" && ret_type != "gboolean" {
                    errors.push(cg_intern(str(
                        "Unsupported return type '", ret_type, "' on signal '", cur_cls, "::", sname,
                        "' (handler '", handler, "'); only 'none' and 'gboolean' are allowed",
                    )));
                } else {
                    let pk = ui_infer_payload_kind(cur_cls, sname);
                    let prev_opt = handler_idx.get(handler);
                    if prev_opt == null {
                        let idx = handlers.len;
                        handlers.push(HandlerInfo { name: handler, payload: pk });
                        handler_idx.insert(handler, idx);
                    } else {
                        let idx: i64 = prev_opt;
                        let prev_pk = handlers[idx].payload;
                        if prev_pk != pk {
                            errors.push(cg_intern(str(
                                "Conflicting signal payload kinds for handler '", handler, "': '", prev_pk, "' vs '", pk, "'",
                            )));
                        }
                    }
                }
            }
        } else if tag_name == "closure" {
            let fn_name = xml_attr_get(attrs, "function");
            if fn_name.len > 0 {
                errors.push(cg_intern(str(
                    "Unsupported <closure function='", fn_name, "'>; synchronous closure expressions are not implemented in GooseBuilderScope",
                )));
            } else {
                errors.push(cg_intern("Unsupported <closure> element without function attribute"));
            }
        }

        if !self_close {
            tag_stack.push(tag_name);
            cls_stack.push(next_cls);
        }
    }

    if tag_stack.len > 0 {
        errors.push(cg_intern(str("Malformed XML: unclosed tag <", tag_stack[tag_stack.len - 1], ">")));
        return;
    }

    // Validate generated struct field identifiers and collisions.
    var seen_fields = dictionary<const u8[:], const u8[:]> {};
    for obj in objects {
        if !cg_is_widget_type(obj.short_cls) { continue; }
        let fname = cg_intern(cg_sanitize_ident(obj.oid));
        if !cg_is_valid_goose_ident(fname) {
            errors.push(cg_intern(str("Object id '", obj.oid, "' produces invalid Goose field identifier '", fname, "'")));
        } else {
            let prev_opt = seen_fields.get(fname);
            if prev_opt != null {
                let prev_oid: const u8[:] = prev_opt;
                errors.push(cg_intern(str(
                    "Generated struct field collision '", fname, "' between object IDs '", prev_oid, "' and '", obj.oid, "'",
                )));
            } else {
                seen_fields.insert(fname, obj.oid);
            }
        }
    }

    // Validate generated enum variants and SIG_* constants.
    var seen_variants = dictionary<const u8[:], const u8[:]> {};
    seen_variants.insert("Unknown", "<reserved>");
    var seen_consts = dictionary<const u8[:], const u8[:]> {};

    for h in handlers {
        let vname = cg_intern(cg_snake_to_pascal(h.name));
        if !cg_is_valid_goose_ident(vname) {
            errors.push(cg_intern(str("Handler '", h.name, "' produces invalid Goose enum variant '", vname, "'")));
        } else {
            let prev_opt = seen_variants.get(vname);
            if prev_opt != null {
                let prev_h: const u8[:] = prev_opt;
                errors.push(cg_intern(str(
                    "Generated enum variant collision '", vname, "' between handler '", h.name, "' and '", prev_h, "'",
                )));
            } else {
                seen_variants.insert(vname, h.name);
            }
        }

        let cname = cg_intern(str("SIG_", cg_to_upper(cg_sanitize_ident(h.name))));
        if !cg_is_valid_goose_ident(cname) {
            errors.push(cg_intern(str("Handler '", h.name, "' produces invalid Goose constant '", cname, "'")));
        } else {
            let prev_opt = seen_consts.get(cname);
            if prev_opt != null {
                let prev_h: const u8[:] = prev_opt;
                errors.push(cg_intern(str(
                    "Generated signal constant collision '", cname, "' between handler '", h.name, "' and '", prev_h, "'",
                )));
            } else {
                seen_consts.insert(cname, h.name);
            }
        }
    }
}

fn ui_emit_goose(
    out_path:    const u8[:],
    ns:          const u8[:],
    embed_path:  const u8[:],
    struct_name: const u8[:],
    enum_name:   const u8[:],
    objects:     const NamedObj[:],
    handlers:    const HandlerInfo[:],
) {
    var out: u8[>..] = [];
    format(out, "// AUTO-GENERATED by tools/gtk_codegen.goose ui. Do not edit manually.\n");
    format(out, "namespace ", ns, ";\n");
    format(out, "import gtk4;\n\n");
    format(out, "const UI_XML: const u8[:] = embed_file(\"", embed_path, "\");\n\n");

    for h, idx in handlers {
        let cname = str("SIG_", cg_to_upper(cg_sanitize_ident(h.name)));
        format(out, "let ", cname, ": i32 = ", idx + 1, ";\n");
    }
    format(out, "\n");

    format(out, "enum ", enum_name, " {\n");
    format(out, "    Unknown,\n");
    for h in handlers {
        let vname = cg_snake_to_pascal(h.name);
        if h.payload == "bool" {
            format(out, "    ", vname, " { active: bool },\n");
        } else if h.payload == "f64" {
            format(out, "    ", vname, " { value: f64 },\n");
        } else if h.payload == "i32" {
            format(out, "    ", vname, " { index: i32 },\n");
        } else {
            format(out, "    ", vname, ",\n");
        }
    }
    format(out, "}\n\n");

    format(out, "fn decode_signal(ev: gtk4::Event, tag_offset: i32 = 0) -> ", enum_name, " {\n");
    format(out, "    let local = ev.tag - tag_offset;\n");
    for h in handlers {
        let cname = str("SIG_", cg_to_upper(cg_sanitize_ident(h.name)));
        let vname = cg_snake_to_pascal(h.name);
        if h.payload == "bool" {
            format(out, "    if local == ", cname, " { return ", enum_name, ".", vname, " { active: ev.int_val != 0 }; }\n");
        } else if h.payload == "f64" {
            format(out, "    if local == ", cname, " { return ", enum_name, ".", vname, " { value: ev.f64_val }; }\n");
        } else if h.payload == "i32" {
            format(out, "    if local == ", cname, " { return ", enum_name, ".", vname, " { index: ev.int_val }; }\n");
        } else {
            format(out, "    if local == ", cname, " { return ", enum_name, ".", vname, "; }\n");
        }
    }
    format(out, "    return ", enum_name, ".Unknown;\n");
    format(out, "}\n\n");

    format(out, "struct ", struct_name, " {\n");
    for obj in objects {
        if cg_is_widget_type(obj.short_cls) {
            format(out, "    ", cg_sanitize_ident(obj.oid), ": gtk4::", obj.short_cls, ",\n");
        }
    }
    format(out, "}\n\n");

    format(out, "fn load(tag_offset: i32 = 0) -> ", struct_name, " {\n");
    format(out, "    let b = gtk4::builder_new();\n");
    for h in handlers {
        let cname = str("SIG_", cg_to_upper(cg_sanitize_ident(h.name)));
        format(out, "    b.bind_signal(\"", h.name, "\", tag_offset + ", cname, ");\n");
    }
    format(out, "    if !b.load_string(UI_XML) {\n");
    format(out, "        gtk4::release(b);\n");
    format(out, "        abort(\"gtk_codegen: failed to load ", embed_path, "\");\n");
    format(out, "    }\n");
    format(out, "    let ui = ", struct_name, " {\n");
    for obj in objects {
        if cg_is_widget_type(obj.short_cls) {
            format(out, "        ", cg_sanitize_ident(obj.oid), ": gtk4::", obj.short_cls, " { widget_id: b.object_id(\"", obj.oid, "\") },\n");
        }
    }
    format(out, "    };\n");
    format(out, "    gtk4::release(b);\n");
    format(out, "    return ui;\n");
    format(out, "}\n\n");

    format(out, "fn release(ui: ", struct_name, ") {\n");
    for obj in objects {
        if cg_is_widget_type(obj.short_cls) {
            format(out, "    ui.", cg_sanitize_ident(obj.oid), ".release_widget();\n");
        }
    }
    format(out, "}\n");

    if !write_file_atomic(out_path, out) {
        cg_fail(str("failed to write ", out_path));
    }
}

fn cmd_ui(
    ui_path:     const u8[:],
    typelib_dir: const u8[:],
    out_path:    const u8[:],
    embed_path:  const u8[:],
    ns_arg:      const u8[:],
    struct_name: const u8[:],
    enum_name:   const u8[:],
    check_only:  bool,
) {
    var xml_data: u8[>..] = [];
    if !read_file(ui_path, xml_data) {
        cg_fail(str("UI file not found or unreadable: ", ui_path));
    }

    var ctx = RepoCtx { .. };
    gi_open_repo(typelib_dir, ctx);
    defer { if ctx.repo != 0 { g_object_unref(ctx.repo); } };

    var objects:  NamedObj[>..]    = [];
    var handlers: HandlerInfo[>..] = [];
    var errors:   const u8[:][>..] = [];
    ui_validate_xml(ctx, xml_data, objects, handlers, errors);

    if errors.len > 0 {
        for e in errors {
            write_stderr(str("gtk_codegen error (", ui_path, "): ", e, "\n"));
        }
        exit(1);
    }

    if check_only {
        print("gtk_codegen ui: ", ui_path, " valid (", objects.len, " named objects, ", handlers.len, " handlers)");
        return;
    }

    if out_path.len == 0 {
        cg_fail("--out is required unless --check-only is set");
    }

    let ns = if ns_arg.len > 0 { ns_arg } else { cg_path_stem(out_path) };
    let emb = if embed_path.len > 0 { embed_path } else { ui_path };
    ui_emit_goose(out_path, ns, emb, struct_name, enum_name, objects, handlers);
    print("gtk_codegen ui: wrote ", out_path, " (", objects.len, " named objects, ", handlers.len, " handlers)");
}

// ---------------------------------------------------------------------------
// CLI entry point.
// ---------------------------------------------------------------------------

fn cg_next_arg(argv: u8[:][>..]&, idx: i64&, flag: const u8[:]) -> const u8[:] {
    idx += 1;
    if idx >= argv.len {
        cg_fail(str("missing value for ", flag));
    }
    return argv[idx];
}

fn main() {
    let argv = args();
    if argv.len < 2 {
        cg_fail("usage: gtk_codegen <api|ui> [options]");
    }
    let cmd = argv[1];

    if cmd == "api" {
        var typelib_dir: const u8[:] = "";
        var out_c:       const u8[:] = "";
        var out_goose:   const u8[:] = "";
        var i:           i64         = 2;
        while i < argv.len {
            let a = argv[i];
            if a == "--typelib-dir" {
                typelib_dir = cg_next_arg(argv, i, a);
            } else if a == "--out-c" {
                out_c = cg_next_arg(argv, i, a);
            } else if a == "--out-goose" {
                out_goose = cg_next_arg(argv, i, a);
            } else {
                cg_fail(str("unknown argument for api: ", a));
            }
            i += 1;
        }
        cmd_api(typelib_dir, out_c, out_goose);
        return;
    }

    if cmd == "ui" {
        var ui_path:     const u8[:] = "";
        var typelib_dir: const u8[:] = "";
        var out_path:    const u8[:] = "";
        var embed_path:  const u8[:] = "";
        var ns_arg:      const u8[:] = "";
        var struct_name: const u8[:] = "UI";
        var enum_name:   const u8[:] = "Signal";
        var check_only = false;
        var i: i64 = 2;
        while i < argv.len {
            let a = argv[i];
            if a == "--typelib-dir" {
                typelib_dir = cg_next_arg(argv, i, a);
            } else if a == "--out" {
                out_path = cg_next_arg(argv, i, a);
            } else if a == "--embed-path" {
                embed_path = cg_next_arg(argv, i, a);
            } else if a == "--namespace" {
                ns_arg = cg_next_arg(argv, i, a);
            } else if a == "--struct-name" {
                struct_name = cg_next_arg(argv, i, a);
            } else if a == "--enum-name" {
                enum_name = cg_next_arg(argv, i, a);
            } else if a == "--check-only" {
                check_only = true;
            } else if a.len > 0 && a[0] == '-' {
                cg_fail(str("unknown flag for ui: ", a));
            } else if ui_path.len == 0 {
                ui_path = a;
            } else {
                cg_fail(str("unexpected extra positional argument: ", a));
            }
            i += 1;
        }
        if ui_path.len == 0 {
            cg_fail("ui requires <ui_file>");
        }
        cmd_ui(ui_path, typelib_dir, out_path, embed_path, ns_arg, struct_name, enum_name, check_only);
        return;
    }

    cg_fail(str("unknown subcommand: ", cmd, " (expected 'api' or 'ui')"));
}
