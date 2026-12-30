// Standalone GTK4 text editor example built with Goose v2026.6 + Blueprint.
// Demonstrates typed Blueprint bindings, TextBuffer modified tracking,
// atomic save, undoable Find & Replace, shortcuts, themes, and font zoom.
import std;
import os;
import gtk4 from "../..";
import editor_gen;

const EDITOR_CSS: const u8[:] = embed_file("ui/editor.css");

let TAG_UI_BASE:       i32 = 0;
let TAG_CLOSE_CONFIRM: i32 = 100;

let TAG_ACT_NEW:        i32 = 201;
let TAG_ACT_OPEN:       i32 = 202;
let TAG_ACT_SAVE:       i32 = 203;
let TAG_ACT_SAVE_AS:    i32 = 204;
let TAG_ACT_FIND:       i32 = 205;
let TAG_ACT_ZOOM_IN:    i32 = 206;
let TAG_ACT_ZOOM_OUT:   i32 = 207;
let TAG_ACT_ZOOM_RESET: i32 = 208;
let TAG_ACT_ABOUT:      i32 = 209;
let TAG_ACT_QUIT:       i32 = 210;
let TAG_ACT_ESCAPE:     i32 = 211;

let TAG_DLG_CONFIRM: i32 = 301;
let TAG_DLG_OPEN:    i32 = 302;
let TAG_DLG_SAVE_AS: i32 = 303;
let TAG_DLG_ABOUT:   i32 = 304;

let PENDING_NONE:  i32 = 0;
let PENDING_NEW:   i32 = 1;
let PENDING_OPEN:  i32 = 2;
let PENDING_CLOSE: i32 = 3;

struct MatchSpan {
    start_byte: i64,
    end_byte:   i64,
    start_char: i64,
    end_char:   i64,
}

fn lower_ascii(b: u8) -> u8 {
    if b >= 'A' && b <= 'Z' { return b + 32; }
    return b;
}

fn bytes_match(hay: const u8[:], pos: i64, needle: const u8[:], match_case: bool) -> bool {
    if pos + needle.len > hay.len { return false; }
    if match_case {
        for i in needle.len {
            if hay[pos + i] != needle[i] { return false; }
        }
        return true;
    }
    for i in needle.len {
        if lower_ascii(hay[pos + i]) != lower_ascii(needle[i]) { return false; }
    }
    return true;
}

fn utf8_char_len(s: const u8[:]) -> i64 {
    var n: i64 = 0;
    each_utf8(s) { _cp => n += 1; };
    return n;
}

fn utf8_step(b: u8) -> i64 {
    if (b & 0xF8) == 0xF0 { return 4; }
    if (b & 0xF0) == 0xE0 { return 3; }
    if (b & 0xE0) == 0xC0 { return 2; }
    return 1;
}

fn find_matches(text: const u8[:], needle: const u8[:], match_case: bool) -> MatchSpan[>..] {
    var out: MatchSpan[>..] = [];
    if needle.len == 0 || text.len < needle.len { return out; }
    let nchars = utf8_char_len(needle);
    var byte_pos: i64 = 0;
    var char_pos: i64 = 0;
    while byte_pos < text.len {
        if bytes_match(text, byte_pos, needle, match_case) {
            out.push(MatchSpan {
                start_byte: byte_pos,
                end_byte:   byte_pos + needle.len,
                start_char: char_pos,
                end_char:   char_pos + nchars,
            });
            byte_pos += needle.len;
            char_pos += nchars;
        } else {
            let step = utf8_step(text[byte_pos]);
            byte_pos += step;
            char_pos += 1;
        }
    }
    return out;
}

fn replace_all_matches(
    text:       const u8[:],
    needle:     const u8[:],
    repl:       const u8[:],
    match_case: bool,
) -> u8[>..], i64 {
    var out: u8[>..] = [];
    let matches = find_matches(text, needle, match_case);
    var cursor: i64 = 0;
    for m in matches {
        for i in cursor..m.start_byte {
            out.push(text[i]);
        }
        for b in repl {
            out.push(b);
        }
        cursor = m.end_byte;
    }
    for i in cursor..text.len {
        out.push(text[i]);
    }
    return out, matches.len;
}

fn basename_of(path: const u8[:]) -> const u8[:] {
    var last: i64 = -1;
    for i in path.len {
        if path[i] == '/' || path[i] == '\\' {
            last = i;
        }
    }
    if last >= 0 && last + 1 < path.len {
        return path[last + 1..];
    }
    return path;
}

fn set_bytes(dst: u8[>..]&, src: const u8[:]) {
    dst.clear();
    for b in src {
        dst.push(b);
    }
}

fn sync_title(ui: editor_gen::EditorUI, path: const u8[:]) {
    let is_mod = ui.text_editor.modified();
    ui.main_window.set_confirm_close(is_mod, TAG_CLOSE_CONFIRM);
    let doc_name = if path.len > 0 { basename_of(path) } else { "Untitled" };
    let dot = if is_mod { " •" } else { "" };
    ui.lbl_doc_title.set_text(str(doc_name, dot));
    ui.lbl_doc_path.set_text(if path.len > 0 { path } else { "New document" });
    ui.main_window.set_title(str(doc_name, dot, " — Goose Editor"));
}

fn update_stats(ui: editor_gen::EditorUI) {
    let text = ui.text_editor.textview_text();
    let chars = utf8_char_len(text);
    let lines = ui.text_editor.line_count();
    let line_word = if lines == 1 { "line" } else { "lines" };
    ui.lbl_stats.set_text(str(lines, " ", line_word, " • ", chars, " chars • ", text.len, " bytes"));
}

fn update_cursor(ui: editor_gen::EditorUI) {
    let ln, col = ui.text_editor.cursor_line_col();
    ui.lbl_cursor.set_text(str("Ln ", ln, ", Col ", col));
}

fn apply_zoom(ui: editor_gen::EditorUI, font_css: gtk4::CssProvider, pt: i64) {
    font_css.update(str("textview.editor-view { font-size: ", pt, "pt; }"));
    ui.lbl_zoom.set_text(str(pt, "pt"));
}

fn apply_theme(ui: editor_gen::EditorUI, index: i32) {
    ui.text_editor.remove_class("theme-sepia");
    ui.text_editor.remove_class("theme-dark");
    if index == 1 {
        ui.text_editor.add_class("theme-sepia");
    } else if index == 2 {
        ui.text_editor.add_class("theme-dark");
    }
}

fn refresh_find(
    ui:        editor_gen::EditorUI,
    match_idx: i64&,
    do_select: bool,
    step:      i64,
) {
    let needle = ui.entry_find.text();
    if needle.len == 0 {
        ui.lbl_matches.set_text("");
        match_idx = 0;
        return;
    }
    let text = ui.text_editor.textview_text();
    let matches = find_matches(text, needle, ui.chk_case.active());
    if matches.len == 0 {
        ui.lbl_matches.set_text("0 matches");
        match_idx = 0;
        return;
    }
    if step != 0 {
        match_idx = (match_idx + step) % matches.len;
    } else if match_idx >= matches.len {
        match_idx = 0;
    }
    let m = matches[match_idx];
    ui.lbl_matches.set_text(str(match_idx + 1, " of ", matches.len));
    if do_select {
        ui.text_editor.select_range(m.start_char as i32, m.end_char as i32);
    }
}

fn open_file_into_editor(
    ui:           editor_gen::EditorUI,
    current_path: u8[>..]&,
    path:         const u8[:],
) -> bool {
    var loaded: u8[>..] = [];
    if !read_file(path, loaded) {
        ui.lbl_notice.set_text(str("Failed to open: ", path));
        return false;
    }
    if !ui.text_editor.set_textview_text(loaded) {
        ui.lbl_notice.set_text("Cannot open: binary or invalid UTF-8");
        return false;
    }
    set_bytes(current_path, path);
    ui.text_editor.set_modified(false);
    ui.text_editor.select_range(0, 0);
    sync_title(ui, current_path);
    update_stats(ui);
    update_cursor(ui);
    ui.lbl_notice.set_text(str("Opened ", basename_of(path)));
    return true;
}

fn save_to_path(
    ui:           editor_gen::EditorUI,
    current_path: u8[>..]&,
    path:         const u8[:],
    set_path:     bool,
) -> bool {
    let text = ui.text_editor.textview_text();
    let target = if set_path { path } else { current_path };
    if !write_file_atomic(target, text) {
        ui.lbl_notice.set_text(str("Save failed: ", target));
        return false;
    }
    if set_path {
        set_bytes(current_path, path);
    }
    ui.text_editor.set_modified(false);
    sync_title(ui, current_path);
    ui.lbl_notice.set_text(str("Saved ", basename_of(current_path)));
    return true;
}

fn reset_new_document(ui: editor_gen::EditorUI, current_path: u8[>..]&) {
    let _ok = ui.text_editor.set_textview_text("");
    current_path.clear();
    ui.text_editor.set_modified(false);
    sync_title(ui, current_path);
    update_stats(ui);
    update_cursor(ui);
    ui.lbl_notice.set_text("New document");
}

fn prompt_unsaved(
    ui:               editor_gen::EditorUI,
    pending_action:   i32&,
    confirm_dlg_open: bool&,
    action:           i32,
    detail:           const u8[:],
    button_label:     const u8[:],
) {
    if confirm_dlg_open { return; }
    pending_action = action;
    confirm_dlg_open = true;
    ui.main_window.alert_choose(
        "Discard unsaved changes?",
        detail,
        str("Cancel\n", button_label),
        0,
        0,
        TAG_DLG_CONFIRM,
    );
}

fn request_action_with_confirm(
    ui:               editor_gen::EditorUI,
    current_path:     u8[>..]&,
    pending_action:   i32&,
    confirm_dlg_open: bool&,
    action:           i32,
) {
    if !ui.text_editor.modified() {
        if action == PENDING_NEW {
            reset_new_document(ui, current_path);
        } else if action == PENDING_OPEN {
            ui.main_window.file_open("Open File", TAG_DLG_OPEN);
        } else if action == PENDING_CLOSE {
            ui.main_window.force_close();
        }
        return;
    }
    if action == PENDING_NEW {
        prompt_unsaved(ui, pending_action, confirm_dlg_open, action, "Creating a new document will discard your current edits.", "Discard & New");
    } else if action == PENDING_OPEN {
        prompt_unsaved(ui, pending_action, confirm_dlg_open, action, "Opening another file will discard your current edits.", "Discard & Open");
    } else if action == PENDING_CLOSE {
        prompt_unsaved(ui, pending_action, confirm_dlg_open, action, "Closing will discard your unsaved edits.", "Discard & Close");
    }
}

fn main() {
    let app = gtk4::init();
    defer gtk4::shutdown(app);
    gtk4::set_app_id("dev.goose.editor", "Goose Editor");

    let _base_css = gtk4::load_css(EDITOR_CSS);
    var zoom_pt: i64 = 13;
    let font_css = gtk4::load_css("textview.editor-view { font-size: 13pt; }");

    let ui = editor_gen::load(TAG_UI_BASE);

    ui.main_window.add_action("new", TAG_ACT_NEW);
    ui.main_window.add_action("open", TAG_ACT_OPEN);
    ui.main_window.add_action("save", TAG_ACT_SAVE);
    ui.main_window.add_action("save_as", TAG_ACT_SAVE_AS);
    ui.main_window.add_action("find", TAG_ACT_FIND);
    ui.main_window.add_action("zoom_in", TAG_ACT_ZOOM_IN);
    ui.main_window.add_action("zoom_out", TAG_ACT_ZOOM_OUT);
    ui.main_window.add_action("zoom_reset", TAG_ACT_ZOOM_RESET);
    ui.main_window.add_action("about", TAG_ACT_ABOUT);
    ui.main_window.add_action("quit", TAG_ACT_QUIT);
    ui.main_window.add_action("escape", TAG_ACT_ESCAPE);

    ui.dd_theme.set_items("Light\nSepia\nDark");
    ui.dd_theme.set_selected(0);

    var current_path:   u8[>..] = [];
    var pending_action: i32     = PENDING_NONE;
    var confirm_dlg_open = false;
    var match_idx: i64 = 0;

    if arg_count() > 1 {
        var cli_path: u8[>..] = [];
        arg(1, cli_path);
        let _ok = open_file_into_editor(ui, current_path, cli_path);
    } else {
        reset_new_document(ui, current_path);
    }

    ui.main_window.present();
    let _focused = ui.text_editor.grab_focus();

    var ev = default<gtk4::Event>();
    while true {
        let st = gtk4::poll_event(ev, -1);
        if st == gtk4::POLL_QUIT { break; }
        if st != gtk4::POLL_EVENT { continue; }

        if ev.kind == gtk4::EVENT_CLOSE_REQUESTED {
            request_action_with_confirm(ui, current_path, pending_action, confirm_dlg_open, PENDING_CLOSE);
            continue;
        }

        if ev.kind == gtk4::EVENT_ACTION {
            if ev.tag == TAG_ACT_NEW {
                request_action_with_confirm(ui, current_path, pending_action, confirm_dlg_open, PENDING_NEW);
            } else if ev.tag == TAG_ACT_OPEN {
                request_action_with_confirm(ui, current_path, pending_action, confirm_dlg_open, PENDING_OPEN);
            } else if ev.tag == TAG_ACT_SAVE {
                if current_path.len > 0 {
                    let _ok = save_to_path(ui, current_path, "", false);
                } else {
                    ui.main_window.file_save("Save File", "untitled.txt", TAG_DLG_SAVE_AS);
                }
            } else if ev.tag == TAG_ACT_SAVE_AS {
                let suggested = if current_path.len > 0 { basename_of(current_path) } else { "untitled.txt" };
                ui.main_window.file_save("Save File As", suggested, TAG_DLG_SAVE_AS);
            } else if ev.tag == TAG_ACT_FIND {
                ui.rev_find.set_reveal_child(true);
                let _f = ui.entry_find.grab_focus();
                refresh_find(ui, match_idx, true, 0);
            } else if ev.tag == TAG_ACT_ZOOM_IN {
                if zoom_pt < 28 {
                    zoom_pt += 1;
                    apply_zoom(ui, font_css, zoom_pt);
                }
            } else if ev.tag == TAG_ACT_ZOOM_OUT {
                if zoom_pt > 10 {
                    zoom_pt -= 1;
                    apply_zoom(ui, font_css, zoom_pt);
                }
            } else if ev.tag == TAG_ACT_ZOOM_RESET {
                zoom_pt = 13;
                apply_zoom(ui, font_css, zoom_pt);
            } else if ev.tag == TAG_ACT_ESCAPE {
                if ui.rev_find.reveal_child() {
                    ui.rev_find.set_reveal_child(false);
                    let _f = ui.text_editor.grab_focus();
                }
            } else if ev.tag == TAG_ACT_ABOUT {
                ui.main_window.alert_choose(
                    "Goose Editor",
                    "Lightweight native GTK4 text editor written in Goose v2026.6.\nBlueprint UI • Atomic Save • Undoable Find & Replace • Native IME.",
                    "OK",
                    0,
                    0,
                    TAG_DLG_ABOUT,
                );
            } else if ev.tag == TAG_ACT_QUIT {
                request_action_with_confirm(ui, current_path, pending_action, confirm_dlg_open, PENDING_CLOSE);
            }
            continue;
        }

        if ev.kind == gtk4::EVENT_DIALOG_RESULT {
            if ev.tag == TAG_DLG_CONFIRM {
                confirm_dlg_open = false;
                let act = pending_action;
                pending_action = PENDING_NONE;
                if ev.int_val == 1 {
                    if act == PENDING_NEW {
                        reset_new_document(ui, current_path);
                    } else if act == PENDING_OPEN {
                        ui.main_window.file_open("Open File", TAG_DLG_OPEN);
                    } else if act == PENDING_CLOSE {
                        ui.main_window.force_close();
                    }
                }
            } else if ev.tag == TAG_DLG_OPEN {
                if ev.int_val == -1 {
                    ui.lbl_notice.set_text(str("Cannot open: ", gtk4::event_str()));
                } else if ev.int_val == 1 {
                    let path = gtk4::event_str();
                    let _ok = open_file_into_editor(ui, current_path, path);
                }
            } else if ev.tag == TAG_DLG_SAVE_AS {
                if ev.int_val == -1 {
                    ui.lbl_notice.set_text(str("Cannot save: ", gtk4::event_str()));
                } else if ev.int_val == 1 {
                    let path = gtk4::event_str();
                    let _ok = save_to_path(ui, current_path, path, true);
                }
            }
            continue;
        }

        if ev.kind == gtk4::EVENT_SIGNAL {
            let sig = editor_gen::decode_signal(ev, TAG_UI_BASE);
            match sig {
                OnBufChanged => {
                    update_stats(ui);
                    if ui.rev_find.reveal_child() {
                        refresh_find(ui, match_idx, false, 0);
                    }
                },
                OnBufModified => {
                    sync_title(ui, current_path);
                },
                OnCursorMoved => {
                    update_cursor(ui);
                },
                OnUndo => {
                    ui.text_editor.undo();
                },
                OnRedo => {
                    ui.text_editor.redo();
                },
                OnFindChanged => {
                    match_idx = 0;
                    refresh_find(ui, match_idx, true, 0);
                },
                OnFindNext => {
                    refresh_find(ui, match_idx, true, 1);
                },
                OnFindPrev => {
                    refresh_find(ui, match_idx, true, -1);
                },
                OnCaseToggled _p => {
                    match_idx = 0;
                    refresh_find(ui, match_idx, true, 0);
                },
                OnFindClose => {
                    ui.rev_find.set_reveal_child(false);
                    let _f = ui.text_editor.grab_focus();
                },
                OnReplaceOne => {
                    let needle = ui.entry_find.text();
                    if needle.len > 0 {
                        let repl = ui.entry_replace.text();
                        let text = ui.text_editor.textview_text();
                        let matches = find_matches(text, needle, ui.chk_case.active());
                        if matches.len > 0 {
                            if match_idx >= matches.len { match_idx = 0; }
                            let m = matches[match_idx];
                            ui.text_editor.select_range(m.start_char as i32, m.end_char as i32);
                            if ui.text_editor.replace_selection(repl) {
                                ui.lbl_notice.set_text("Replaced 1 match");
                                refresh_find(ui, match_idx, true, 0);
                            }
                        } else {
                            ui.lbl_matches.set_text("0 matches");
                        }
                    }
                },
                OnReplaceAll => {
                    let needle = ui.entry_find.text();
                    if needle.len > 0 {
                        let repl = ui.entry_replace.text();
                        let text = ui.text_editor.textview_text();
                        let updated, count = replace_all_matches(text, needle, repl, ui.chk_case.active());
                        if count > 0 {
                            if ui.text_editor.replace_all_text(updated) {
                                let word = if count == 1 { "match" } else { "matches" };
                                ui.lbl_notice.set_text(str("Replaced ", count, " ", word));
                                match_idx = 0;
                                refresh_find(ui, match_idx, false, 0);
                            }
                        } else {
                            ui.lbl_notice.set_text("No matches to replace");
                        }
                    }
                },
                OnWrapToggled p => {
                    ui.text_editor.set_wrap(p.active);
                },
                OnThemeChanged p => {
                    apply_theme(ui, p.index);
                },
                Unknown => {},
            }
        }
    }
}
