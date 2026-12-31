// Automated tests for gtk_codegen.goose drift, FFI symbol parity, and UI validation.
import std;
import os;
import ffi;
import dictionary;

extern "glib" {
    fn g_spawn_command_line_sync(
        cmd_line: const u8&,
        std_out:  u64&,
        std_err:  u64&,
        status:   i32&,
        err:      u64&,
    ) -> i32;
    fn g_spawn_check_wait_status(wait_status: i32, err: u64&) -> i32;
    fn g_dir_make_tmp(tmpl: const u8&, err: u64&) -> u64;
    fn g_free(mem: u64);
    fn g_error_free(err: u64);
}

var tc_str_arena: u8[>..] = [];

fn tc_push_arena(s: const u8[:]) -> i64 {
    let start = tc_str_arena.len;
    for b in s { tc_str_arena.push(b); }
    return start;
}

fn tc_intern(s: const u8[:]) -> const u8[:] {
    let start = tc_push_arena(s);
    return tc_str_arena[start..(start + s.len)];
}

fn tc_to_cstr(s: const u8[:]) -> u8[>..] {
    var buf: u8[>..] = [];
    for b in s { buf.push(b); }
    buf.push(0);
    return buf;
}

fn tc_read_u64_le(bytes: const u8[:], offset: i64) -> u64 {
    var v: u64 = 0;
    for i in 8 {
        v = v | ((bytes[offset + i] as u64) << ((i * 8) as u64));
    }
    return v;
}

fn tc_gerror_message(err_ptr: u64) -> u8[>..] {
    if err_ptr == 0 { return str("unknown GLib error"); }
    let raw = ffi::bytes(err_ptr, 16);
    if raw.len < 16 { return str("unknown GLib error"); }
    let msg_ptr = tc_read_u64_le(raw, 8);
    if msg_ptr == 0 { return str("unknown GLib error"); }
    return ffi::cstr(msg_ptr);
}

fn tc_is_alpha(b: u8) -> bool {
    return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z');
}

fn tc_is_ident_char(b: u8) -> bool {
    return tc_is_alpha(b) || (b >= '0' && b <= '9') || b == '_';
}

fn tc_is_ws(b: u8) -> bool {
    return b == ' ' || b == '\t' || b == '\r' || b == '\n';
}

fn tc_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if needle.len > hay.len { return false; }
    let limit = hay.len - needle.len;
    var i: i64 = 0;
    while i <= limit {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
        i += 1;
    }
    return false;
}

fn tc_parent_dir(path: const u8[:]) -> const u8[:] {
    var end = path.len;
    while end > 1 && (path[end - 1] == '/' || path[end - 1] == '\\') {
        end -= 1;
    }
    var slash: i64 = -1;
    for i in end {
        if path[i] == '/' || path[i] == '\\' { slash = i; }
    }
    if slash <= 0 { return "/"; }
    return path[0..slash];
}

fn tc_find_goose(root: const u8[:]) -> const u8[:] {
    var from_env: u8[>..] = [];
    if env("GOOSE", from_env) && from_env.len > 0 {
        var has_slash = false;
        for b in from_env {
            if b == '/' || b == '\\' { has_slash = true; break; }
        }
        if !has_slash || file_exists(from_env) {
            return tc_intern(from_env);
        }
    }
    let bundled = str(tc_parent_dir(root), "/goose-v2026.6-linux-x64/goose");
    if file_exists(bundled) {
        return tc_intern(bundled);
    }
    return "goose";
}

fn tc_append_shell_arg(out: u8[>..]&, arg: const u8[:]) {
    if out.len > 0 { out.push(' '); }
    out.push('\'');
    for b in arg {
        if b == '\'' {
            format(out, "'\\''");
        } else {
            out.push(b);
        }
    }
    out.push('\'');
}

fn tc_run_codegen(
    goose_bin: const u8[:],
    codegen:   const u8[:],
    extra:     const u8[:][:],
    std_out:   u8[>..]&,
    std_err:   u8[>..]&,
) -> bool {
    std_out.clear();
    std_err.clear();

    var cmd: u8[>..] = [];
    tc_append_shell_arg(cmd, goose_bin);
    tc_append_shell_arg(cmd, codegen);
    tc_append_shell_arg(cmd, "--");
    for a in extra {
        tc_append_shell_arg(cmd, a);
    }

    let cmd_c = tc_to_cstr(cmd);
    var out_ptr: u64 = 0;
    var err_ptr: u64 = 0;
    var status:  i32 = 0;
    var gerr:    u64 = 0;

    let spawned = g_spawn_command_line_sync(cmd_c[0], out_ptr, err_ptr, status, gerr);
    if out_ptr != 0 {
        ffi::cstr(out_ptr, std_out);
        g_free(out_ptr);
    }
    if err_ptr != 0 {
        ffi::cstr(err_ptr, std_err);
        g_free(err_ptr);
    }
    if spawned == 0 {
        if gerr != 0 {
            format(std_err, "spawn failed: ", tc_gerror_message(gerr));
            g_error_free(gerr);
        } else {
            format(std_err, "spawn failed");
        }
        return false;
    }
    if gerr != 0 { g_error_free(gerr); }

    var wait_err: u64 = 0;
    let ok_wait = g_spawn_check_wait_status(status, wait_err);
    if wait_err != 0 { g_error_free(wait_err); }
    return ok_wait != 0;
}

fn tc_make_tmp_dir() -> u8[>..] {
    let tmpl = tc_to_cstr("goose-gtk4-test-XXXXXX");
    var gerr: u64 = 0;
    let ptr = g_dir_make_tmp(tmpl[0], gerr);
    if ptr == 0 {
        let msg = tc_gerror_message(gerr);
        if gerr != 0 { g_error_free(gerr); }
        abort(str("g_dir_make_tmp failed: ", msg));
    }
    let dir = ffi::cstr(ptr);
    g_free(ptr);
    return dir;
}

fn tc_read_all(path: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    if !read_file(path, out) {
        abort(str("failed to read file: ", path));
    }
    return out;
}

fn tc_write_ui(path: const u8[:], body: const u8[:]) {
    var xml: u8[>..] = [];
    format(xml, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<interface>\n", body, "\n</interface>\n");
    if !write_file(path, xml) {
        abort(str("failed to write temp UI file: ", path));
    }
}

// ---------------------------------------------------------------------------
// Source scanning helpers for FFI symbol parity.
// ---------------------------------------------------------------------------

fn tc_strip_line_comments(src: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var i:   i64     = 0;
    var in_str = false;
    while i < src.len {
        let c = src[i];
        if in_str {
            out.push(c);
            if c == '\\' && i + 1 < src.len {
                out.push(src[i + 1]);
                i += 2;
                continue;
            }
            if c == '"' { in_str = false; }
            i += 1;
            continue;
        }
        if c == '"' {
            in_str = true;
            out.push(c);
            i += 1;
            continue;
        }
        if c == '/' && i + 1 < src.len && src[i + 1] == '/' {
            while i < src.len && src[i] != '\n' { i += 1; }
            continue;
        }
        out.push(c);
        i += 1;
    }
    return out;
}

fn tc_strip_c_comments(src: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var i:   i64     = 0;
    var in_str = false;
    while i < src.len {
        let c = src[i];
        if in_str {
            out.push(c);
            if c == '\\' && i + 1 < src.len {
                out.push(src[i + 1]);
                i += 2;
                continue;
            }
            if c == '"' { in_str = false; }
            i += 1;
            continue;
        }
        if c == '"' {
            in_str = true;
            out.push(c);
            i += 1;
            continue;
        }
        if c == '/' && i + 1 < src.len && src[i + 1] == '/' {
            while i < src.len && src[i] != '\n' { i += 1; }
            continue;
        }
        if c == '/' && i + 1 < src.len && src[i + 1] == '*' {
            i += 2;
            while i + 1 < src.len && !(src[i] == '*' && src[i + 1] == '/') { i += 1; }
            if i + 1 < src.len { i += 2; } else { i = src.len; }
            out.push(' ');
            continue;
        }
        out.push(c);
        i += 1;
    }
    return out;
}

fn tc_match_word(s: const u8[:], pos: i64, word: const u8[:]) -> bool {
    if pos + word.len > s.len { return false; }
    if pos > 0 && tc_is_ident_char(s[pos - 1]) { return false; }
    for j in word.len {
        if s[pos + j] != word[j] { return false; }
    }
    if pos + word.len < s.len && tc_is_ident_char(s[pos + word.len]) { return false; }
    return true;
}

fn tc_extract_extern_syms(goose_src: const u8[:], out: const u8[:][>..]&) {
    let clean = tc_strip_line_comments(goose_src);
    var seen = dictionary<const u8[:], i64> {};
    var i: i64 = 0;
    while i < clean.len {
        if tc_match_word(clean, i, "extern") {
            var p = i + 6;
            while p < clean.len && tc_is_ws(clean[p]) { p += 1; }
            if tc_match_word(clean, p, "fn") {
                p += 2;
                // Advance to ';' while capturing the last `= "sym"` before it.
                var last_sym: const u8[:] = "";
                while p < clean.len && clean[p] != ';' {
                    if clean[p] == '=' {
                        var q = p + 1;
                        while q < clean.len && tc_is_ws(clean[q]) { q += 1; }
                        if q < clean.len && clean[q] == '"' {
                            q += 1;
                            let sstart = q;
                            while q < clean.len && clean[q] != '"' { q += 1; }
                            if q < clean.len {
                                last_sym = tc_intern(clean[sstart..q]);
                                p = q + 1;
                                continue;
                            }
                        }
                    }
                    p += 1;
                }
                if last_sym.len > 0 && !seen.contains(last_sym) {
                    seen.insert(last_sym, 1);
                    out.push(last_sym);
                }
                i = p + 1;
                continue;
            }
        }
        i += 1;
    }
}

fn tc_has_c_definition(c_clean: const u8[:], sym: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < c_clean.len {
        if tc_match_word(c_clean, i, sym) {
            var p = i + sym.len;
            while p < c_clean.len && tc_is_ws(c_clean[p]) { p += 1; }
            if p < c_clean.len && c_clean[p] == '(' {
                var depth: i64 = 1;
                p += 1;
                while p < c_clean.len && depth > 0 {
                    if c_clean[p] == '(' {
                        depth += 1;
                    } else if c_clean[p] == ')' {
                        depth -= 1;
                    } else if c_clean[p] == ';' {
                        break;
                    }
                    p += 1;
                }
                if depth == 0 {
                    while p < c_clean.len && tc_is_ws(c_clean[p]) { p += 1; }
                    if p < c_clean.len && c_clean[p] == '{' {
                        return true;
                    }
                }
            }
        }
        i += 1;
    }
    return false;
}

// ---------------------------------------------------------------------------
// Test runner state & suites.
// ---------------------------------------------------------------------------

struct Runner {
    goose_bin: const u8[:],
    codegen:   const u8[:],
    root:      const u8[:],
    passed:    i64 = 0,
    failed:    i64 = 0,
}

fn tc_record(r: Runner&, name: const u8[:], ok: bool, detail: const u8[:]) {
    if ok {
        r.passed += 1;
    } else {
        r.failed += 1;
        write_stderr(str("FAIL ", name, ": ", detail, "\n"));
    }
}

fn tc_test_api_sync(r: Runner&) {
    let td = tc_make_tmp_dir();
    let out_c = str(td, "/gtk4_gen.c");
    let out_g = str(td, "/gen_widgets.goose");
    defer {
        delete_file(out_c);
        delete_file(out_g);
        delete_dir(td);
    };

    var args_v: const u8[:][>..] = [];
    args_v.push("api");
    args_v.push("--out-c");
    args_v.push(out_c);
    args_v.push("--out-goose");
    args_v.push(out_g);

    var so: u8[>..] = [];
    var se: u8[>..] = [];
    let ok = tc_run_codegen(r.goose_bin, r.codegen, args_v, so, se);
    if !ok {
        tc_record(r, "api_codegen_in_sync", false, str("codegen exited non-zero: ", se));
        return;
    }
    let got_c = tc_read_all(out_c);
    let exp_c = tc_read_all(str(r.root, "/src/gtk4_gen.c"));
    if got_c != exp_c {
        tc_record(r, "api_codegen_in_sync", false, "src/gtk4_gen.c out of sync with gtk_codegen.goose");
        return;
    }
    let got_g = tc_read_all(out_g);
    let exp_g = tc_read_all(str(r.root, "/gen_widgets.goose"));
    if got_g != exp_g {
        tc_record(r, "api_codegen_in_sync", false, "gen_widgets.goose out of sync with gtk_codegen.goose");
        return;
    }
    tc_record(r, "api_codegen_in_sync", true, "");
}

struct UISyncSpec {
    ui_rel:     const u8[:],
    gen_rel:    const u8[:],
    out_name:   const u8[:],
    embed_path: const u8[:],
    ns:         const u8[:],
    sname:      const u8[:],
    ename:      const u8[:],
}

fn tc_test_ui_sync(r: Runner&) {
    let td = tc_make_tmp_dir();
    let specs: UISyncSpec[3] = [
        UISyncSpec {
            ui_rel:     "examples/showcase/ui/app.ui",
            gen_rel:    "examples/showcase/ui_gen.goose",
            out_name:   "ui_gen.goose",
            embed_path: "ui/app.ui",
            ns:         "ui_gen",
            sname:      "AppUI",
            ename:      "Signal",
        },
        UISyncSpec {
            ui_rel:     "examples/showcase/ui/task_row.ui",
            gen_rel:    "examples/showcase/task_row_gen.goose",
            out_name:   "task_row_gen.goose",
            embed_path: "ui/task_row.ui",
            ns:         "task_row_gen",
            sname:      "TaskRowUI",
            ename:      "TaskRowSignal",
        },
        UISyncSpec {
            ui_rel:     "examples/editor/ui/editor.ui",
            gen_rel:    "examples/editor/editor_gen.goose",
            out_name:   "editor_gen.goose",
            embed_path: "ui/editor.ui",
            ns:         "editor_gen",
            sname:      "EditorUI",
            ename:      "EditorSignal",
        },
    ];
    defer {
        for sp in specs {
            delete_file(str(td, "/", sp.out_name));
        }
        delete_dir(td);
    };

    var all_ok = true;
    var err_msg: u8[>..] = [];
    for sp in specs {
        let out_p = str(td, "/", sp.out_name);
        let ui_p = str(r.root, "/", sp.ui_rel);
        var args_v: const u8[:][>..] = [];
        args_v.push("ui");
        args_v.push(ui_p);
        args_v.push("--out");
        args_v.push(out_p);
        args_v.push("--embed-path");
        args_v.push(sp.embed_path);
        args_v.push("--namespace");
        args_v.push(sp.ns);
        args_v.push("--struct-name");
        args_v.push(sp.sname);
        args_v.push("--enum-name");
        args_v.push(sp.ename);

        var so: u8[>..] = [];
        var se: u8[>..] = [];
        if !tc_run_codegen(r.goose_bin, r.codegen, args_v, so, se) {
            all_ok = false;
            format(err_msg, sp.ui_rel, ": ", se);
            break;
        }
        let got = tc_read_all(out_p);
        let exp = tc_read_all(str(r.root, "/", sp.gen_rel));
        if got != exp {
            all_ok = false;
            format(err_msg, sp.gen_rel, " out of sync with ", sp.ui_rel);
            break;
        }
    }
    tc_record(r, "ui_codegen_in_sync", all_ok, err_msg);
}

fn tc_test_ffi_parity(
    r:           Runner&,
    name:        const u8[:],
    goose_files: const u8[:][:],
    c_files:     const u8[:][:],
    min_syms:    i64,
) {
    var g_all: u8[>..] = [];
    for gf in goose_files {
        let content = tc_read_all(str(r.root, "/", gf));
        format(g_all, content, "\n");
    }
    var c_all: u8[>..] = [];
    for cf in c_files {
        let content = tc_read_all(str(r.root, "/", cf));
        format(c_all, content, "\n");
    }
    var syms: const u8[:][>..] = [];
    tc_extract_extern_syms(g_all, syms);
    if syms.len < min_syms {
        tc_record(r, name, false, str("expected >= ", min_syms, " extern symbols, got ", syms.len));
        return;
    }
    let c_clean = tc_strip_c_comments(c_all);
    var missing: u8[>..] = [];
    for sym in syms {
        if !tc_has_c_definition(c_clean, sym) {
            if missing.len > 0 { format(missing, ", "); }
            format(missing, sym);
        }
    }
    if missing.len > 0 {
        tc_record(r, name, false, str("missing C definitions: ", missing));
        return;
    }
    tc_record(r, name, true, "");
}

fn tc_test_positive_ui(r: Runner&) {
    let td = tc_make_tmp_dir();
    let ui_p = str(td, "/case.ui");
    defer {
        delete_file(ui_p);
        delete_dir(td);
    };
    var full_body: u8[>..] = [];
    format(full_body, "  <object class=\"GtkOverlay\" id=\"host\"/>\n");
    format(full_body, "  <object class=\"GtkButton\" id=\"btn\">\n");
    format(full_body, "    <signal name=\"clicked\" handler=\"on_click\"/>\n");
    format(full_body, "  </object>\n");
    format(full_body, "  <object class=\"GtkTextBuffer\" id=\"buf\">\n");
    format(full_body, "    <signal name=\"modified-changed\" handler=\"on_mod\"/>\n");
    format(full_body, "    <signal name=\"notify::cursor-position\" handler=\"on_cursor\"/>\n");
    format(full_body, "  </object>\n");
    format(full_body, "  <object class=\"GtkEntry\" id=\"entry\">\n");
    format(full_body, "    <signal name=\"changed\" handler=\"on_entry_changed\"/>\n");
    format(full_body, "  </object>\n");
    format(full_body, "  <object class=\"GtkDropDown\" id=\"dd\">\n");
    format(full_body, "    <signal name=\"notify::selected\" handler=\"on_sel\"/>\n");
    format(full_body, "  </object>\n");
    format(full_body, "  <object class=\"GtkSwitch\" id=\"sw\">\n");
    format(full_body, "    <signal name=\"state-set\" handler=\"on_state\"/>\n");
    format(full_body, "  </object>\n");
    tc_write_ui(ui_p, full_body);

    var args_v: const u8[:][>..] = [];
    args_v.push("ui");
    args_v.push(ui_p);
    args_v.push("--check-only");

    var so: u8[>..] = [];
    var se: u8[>..] = [];
    let ok = tc_run_codegen(r.goose_bin, r.codegen, args_v, so, se);
    if !ok {
        tc_record(r, "positive_ui_validation", false, str("unexpected failure: ", se));
        return;
    }
    if !tc_contains(so, "valid") {
        tc_record(r, "positive_ui_validation", false, str("expected 'valid' in stdout, got: ", so));
        return;
    }
    tc_record(r, "positive_ui_validation", true, "");
}

struct NegCase {
    label:    const u8[:],
    body:     const u8[:],
    expected: const u8[:],
}

fn tc_test_negative_ui(r: Runner&) {
    let cases: NegCase[17] = [
        NegCase {
            label:    "unknown_class",
            body:     "<object class=\"GtkNonExistentWidget\" id=\"w\"><signal name=\"clicked\" handler=\"on_c\"/></object>",
            expected: "Unknown GTK/GObject class",
        },
        NegCase {
            label:    "unknown_signal",
            body:     "<object class=\"GtkButton\" id=\"b\"><signal name=\"no-such-signal\" handler=\"on_c\"/></object>",
            expected: "Unknown signal 'no-such-signal'",
        },
        NegCase {
            label:    "empty_detail",
            body:     "<object class=\"GtkButton\" id=\"b\"><signal name=\"notify::\" handler=\"on_c\"/></object>",
            expected: "Empty signal detail",
        },
        NegCase {
            label:    "noncanonical_notify_detail",
            body:     "<object class=\"GtkTextBuffer\" id=\"b\"><signal name=\"notify::cursor_position\" handler=\"on_c\"/></object>",
            expected: "Noncanonical property detail",
        },
        NegCase {
            label:    "unknown_notify_property",
            body:     "<object class=\"GtkButton\" id=\"b\"><signal name=\"notify::no-such-prop\" handler=\"on_c\"/></object>",
            expected: "Unknown property 'no-such-prop'",
        },
        NegCase {
            label:    "detail_on_nondetailed_signal",
            body:     "<object class=\"GtkButton\" id=\"b\"><signal name=\"clicked::extra\" handler=\"on_c\"/></object>",
            expected: "does not support detail",
        },
        NegCase {
            label:    "unsupported_return_utf8",
            body:     "<object class=\"GtkComboBox\" id=\"c\"><signal name=\"format-entry-text\" handler=\"on_fmt\"/></object>",
            expected: "Unsupported return type",
        },
        NegCase {
            label:    "unsupported_return_gint",
            body:     "<object class=\"GtkSpinButton\" id=\"s\"><signal name=\"input\" handler=\"on_in\"/></object>",
            expected: "Unsupported return type",
        },
        NegCase {
            label:    "unsupported_closure",
            body:     "<object class=\"GtkLabel\" id=\"l\"><binding name=\"label\"><closure type=\"gchararray\" function=\"fmt_fn\"/></binding></object>",
            expected: "Unsupported <closure",
        },
        NegCase {
            label:    "conflicting_payload_kinds",
            body:     "<object class=\"GtkCheckButton\" id=\"c\"><signal name=\"toggled\" handler=\"on_shared\"/></object><object class=\"GtkButton\" id=\"b\"><signal name=\"clicked\" handler=\"on_shared\"/></object>",
            expected: "Conflicting signal payload kinds",
        },
        NegCase {
            label:    "duplicate_object_id",
            body:     "<object class=\"GtkButton\" id=\"dup\"/><object class=\"GtkLabel\" id=\"dup\"/>",
            expected: "Duplicate object id 'dup'",
        },
        NegCase {
            label:    "invalid_field_ident_digit",
            body:     "<object class=\"GtkButton\" id=\"123bad\"/>",
            expected: "invalid Goose field identifier",
        },
        NegCase {
            label:    "invalid_field_ident_keyword",
            body:     "<object class=\"GtkButton\" id=\"match\"/>",
            expected: "invalid Goose field identifier",
        },
        NegCase {
            label:    "field_ident_collision",
            body:     "<object class=\"GtkButton\" id=\"foo-bar\"/><object class=\"GtkLabel\" id=\"foo_bar\"/>",
            expected: "Generated struct field collision",
        },
        NegCase {
            label:    "invalid_handler_ident",
            body:     "<object class=\"GtkButton\" id=\"b\"><signal name=\"clicked\" handler=\"123_bad\"/></object>",
            expected: "invalid Goose enum variant",
        },
        NegCase {
            label:    "enum_variant_collision",
            body:     "<object class=\"GtkButton\" id=\"b1\"><signal name=\"clicked\" handler=\"on_foo\"/></object><object class=\"GtkButton\" id=\"b2\"><signal name=\"clicked\" handler=\"on-foo\"/></object>",
            expected: "Generated enum variant collision",
        },
        NegCase {
            label:    "enum_variant_reserved_unknown",
            body:     "<object class=\"GtkButton\" id=\"b\"><signal name=\"clicked\" handler=\"unknown\"/></object>",
            expected: "Generated enum variant collision",
        },
    ];

    let td = tc_make_tmp_dir();
    let ui_p = str(td, "/case.ui");
    defer {
        delete_file(ui_p);
        delete_dir(td);
    };

    for c in cases {
        tc_write_ui(ui_p, c.body);
        var args_v: const u8[:][>..] = [];
        args_v.push("ui");
        args_v.push(ui_p);
        args_v.push("--check-only");
        var so: u8[>..] = [];
        var se: u8[>..] = [];
        let ok = tc_run_codegen(r.goose_bin, r.codegen, args_v, so, se);
        let tname = str("negative/", c.label);
        if ok {
            tc_record(r, tname, false, "unexpectedly exited 0");
        } else if !tc_contains(se, c.expected) {
            tc_record(r, tname, false, str("missing '", c.expected, "' in stderr: ", se));
        } else {
            tc_record(r, tname, true, "");
        }
    }
}

fn main() {
    let res_dir = resource_dir();
    let root = tc_parent_dir(res_dir);
    let goose_bin = tc_find_goose(root);
    let codegen = str(root, "/tools/gtk_codegen.goose");

    var r = Runner {
        goose_bin: goose_bin,
        codegen:   codegen,
        root:      root,
    };

    tc_test_api_sync(r);
    tc_test_ui_sync(r);

    var g4: const u8[:][>..] = [];
    g4.push("gtk4.goose");
    g4.push("runtime.goose");
    g4.push("input.goose");
    g4.push("gen_widgets.goose");
    var c4: const u8[:][>..] = [];
    c4.push("src/gtk4_shim.c");
    c4.push("src/gtk4_transfer.c");
    c4.push("src/gtk4_runtime.c");
    c4.push("src/gtk4_input.c");
    c4.push("src/gtk4_gen.c");
    tc_test_ffi_parity(r, "gtk4_symbols_defined", g4, c4, 205);

    var gw: const u8[:][>..] = [];
    gw.push("gtk4_wake/gtk4_wake.goose");
    var cw: const u8[:][>..] = [];
    cw.push("gtk4_wake/src/gtk4_wake.c");
    tc_test_ffi_parity(r, "gtk4_wake_symbols_defined", gw, cw, 1);

    tc_test_positive_ui(r);
    tc_test_negative_ui(r);

    let total = r.passed + r.failed;
    print("test_codegen: ", r.passed, "/", total, " passed");
    if r.failed > 0 {
        exit(1);
    }
}
