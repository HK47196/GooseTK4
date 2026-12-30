import std;
import os;
import gtk4 from "../..";
import ui_gen;
import task_row_gen;

const APP_CSS: const u8[:] = embed_file("ui/style.css");

// Disjoint event tag namespaces.
let TAG_UI_BASE:          i32 = 0;
let TAG_CLOSE_CONFIRM:    i32 = 100;
let TAG_ACT_ADD:          i32 = 201;
let TAG_ACT_OPEN:         i32 = 202;
let TAG_ACT_SAVE:         i32 = 203;
let TAG_ACT_ABOUT:        i32 = 204;
let TAG_ACT_QUIT:         i32 = 205;
let TAG_DLG_CLOSE:        i32 = 301;
let TAG_DLG_OPEN:         i32 = 302;
let TAG_DLG_SAVE:         i32 = 303;
let TAG_DLG_ABOUT:        i32 = 304;
let TAG_DLG_CONFIRM_OPEN: i32 = 305;
let TAG_ANIM_TIMER:       i32 = 401;

let TAG_TASK_BASE:   i32 = 10000;
let TAG_TASK_STRIDE: i32 = 10;

let CANVAS_W: i32 = 320;
let CANVAS_H: i32 = 160;

struct Task {
    id:   i32,
    done: bool,
    ui:   task_row_gen::TaskRowUI,
}

var tasks:        Task[>..] = [];
var next_task_id: i32       = 1;

fn update_task_stats(lbl: gtk4::Label) {
    var done_count: i64 = 0;
    for t in tasks {
        if t.done { done_count += 1; }
    }
    lbl.set_text(str(done_count, " done / ", tasks.len, " total"));
}

fn update_text_stats(notes: gtk4::TextView, lbl: gtk4::Label) {
    let text = notes.textview_text();
    var chars: i64 = 0;
    each_utf8(text) { _cp => chars += 1; };
    let lines = notes.line_count();
    let line_word = if lines == 1 { "line" } else { "lines" };
    lbl.set_text(str(text.len, " bytes • ", chars, " chars • ", lines, " ", line_word));
}

fn add_task(list: gtk4::ListBox, text: const u8[:], done: bool, lbl_stats: gtk4::Label) {
    let id = next_task_id;
    next_task_id += 1;
    let row_ui = task_row_gen::load(TAG_TASK_BASE + id * TAG_TASK_STRIDE);
    row_ui.chk_done.set_label(text);
    row_ui.chk_done.set_active(done);
    if done {
        row_ui.chk_done.add_class("done-task");
    }
    list.append_widget(row_ui.row.as_widget());
    tasks.push(Task { id: id, done: done, ui: row_ui });
    update_task_stats(lbl_stats);
}

fn release_task(list: gtk4::ListBox, t: Task) {
    list.remove_widget(t.ui.row.as_widget());
    task_row_gen::release(t.ui);
}

fn remove_tasks(list: gtk4::ListBox, lbl_stats: gtk4::Label, remove_done: bool, target_id: i32) {
    var kept: Task[>..] = [];
    for t in tasks {
        let drop_it = if remove_done { t.done } else { t.id == target_id };
        if drop_it {
            release_task(list, t);
        } else {
            kept.push(t);
        }
    }
    tasks.clear();
    for t in kept {
        tasks.push(t);
    }
    update_task_stats(lbl_stats);
}

fn toggle_task(id: i32, active: bool, lbl_stats: gtk4::Label) {
    for &t in tasks {
        if t.id == id {
            t.done = active;
            if active {
                t.ui.chk_done.add_class("done-task");
            } else {
                t.ui.chk_done.remove_class("done-task");
            }
            break;
        }
    }
    update_task_stats(lbl_stats);
}

fn apply_font_size(font_css: gtk4::CssProvider, pt: i64) {
    font_css.update(str("textview.notes-view { font-size: ", pt, "pt; }"));
}

fn tri_wave(v: i64) -> i64 {
    let m = v % 512;
    if m < 256 { return m; }
    return 511 - m;
}

fn render_canvas(
    pic:      gtk4::Picture,
    progress: gtk4::ProgressBar,
    pixels:   u8[>..]&,
    pattern:  i32,
    phase:    i64,
) {
    pixels.clear();
    let w = CANVAS_W as i64;
    let h = CANVAS_H as i64;
    for y in h {
        for x in w {
            var r: i64 = 0;
            var g: i64 = 0;
            var b: i64 = 0;
            if pattern == 0 {
                let w1 = tri_wave(x * 3 + phase * 5);
                let w2 = tri_wave(y * 5 + phase * 3);
                let w3 = tri_wave(x * 2 + y * 3 - phase * 4);
                r = (w1 + w3) / 2;
                g = (w2 + (255 - w1)) / 2;
                b = (w2 + w3) / 2;
            } else if pattern == 1 {
                let cx = ((x + phase) / 16) % 2;
                let cy = ((y + phase / 2) / 16) % 2;
                if cx == cy {
                    r = 45;
                    g = 128;
                    b = 224;
                } else {
                    r = 24;
                    g = 28;
                    b = 40;
                }
            } else {
                r = tri_wave(x * 255 / w + phase * 2);
                g = tri_wave(y * 255 / h + phase * 3);
                b = 255 - ((r + g) / 2);
            }
            pixels.push((r & 255) as u8);
            pixels.push((g & 255) as u8);
            pixels.push((b & 255) as u8);
            pixels.push(255);
        }
    }
    pic.set_rgba8(CANVAS_W, CANVAS_H, pixels);
    progress.set_fraction((phase % 200) / 200.0);
    progress.set_text(str("Phase ", phase % 200, " / 200"));
}

fn populate_virtual_list(store: gtk4::ListStore, lbl_status: gtk4::Label) {
    store.clear_rows();
    for i in 1..5001 {
        store.append_row(i, str("Virtual Row #", i), str("group ", i % 10, " • id=", i));
    }
    lbl_status.set_text(str(store.row_count(), " rows"));
}

fn handle_add_task(ui: ui_gen::AppUI) {
    let raw = ui.entry_task.text();
    let trimmed = trim(raw);
    if trimmed.len > 0 {
        add_task(ui.list_tasks, trimmed, false, ui.lbl_task_stats);
        ui.entry_task.set_text("");
    }
}

fn sync_modified_ui(ui: ui_gen::AppUI) {
    let is_mod = ui.text_notes.modified();
    ui.main_window.set_confirm_close(is_mod, TAG_CLOSE_CONFIRM);
    if is_mod {
        ui.main_window.set_title("Goose + GTK4 Showcase •");
    } else {
        ui.main_window.set_title("Goose + GTK4 Showcase");
    }
}

fn request_close(ui: ui_gen::AppUI, close_dlg_open: bool&) {
    if !ui.text_notes.modified() {
        ui.main_window.force_close();
        return;
    }
    if close_dlg_open { return; }
    close_dlg_open = true;
    ui.main_window.alert_choose(
        "Discard unsaved changes?",
        "Your scratchpad notes have been modified since the last save.",
        "Cancel\nDiscard & Close",
        0,
        0,
        TAG_DLG_CLOSE,
    );
}

fn main() {
    let app = gtk4::init();
    defer gtk4::shutdown(app);
    gtk4::set_app_id("dev.goose.gtk4showcase", "Goose + GTK4 Showcase");

    let _base_css = gtk4::load_css(APP_CSS);
    let font_css = gtk4::load_css("textview.notes-view { font-size: 14pt; }");

    let ui = ui_gen::load(TAG_UI_BASE);

    // Register window actions for Blueprint ShortcutController & menu.
    ui.main_window.add_action("add", TAG_ACT_ADD);
    ui.main_window.add_action("open", TAG_ACT_OPEN);
    ui.main_window.add_action("save", TAG_ACT_SAVE);
    ui.main_window.add_action("about", TAG_ACT_ABOUT);
    ui.main_window.add_action("quit", TAG_ACT_QUIT);

    // Virtualized ListView store.
    let store = gtk4::liststore_new();
    defer gtk4::liststore_release(store);
    ui.list_items.bind_store(store);

    // Procedural RGBA8 canvas setup; animation timer starts only when toggled ON.
    ui.dd_pattern.set_items("Plasma Waves\nCheckerboard\nColor Gradient");
    ui.dd_pattern.set_selected(0);
    var pixels:  u8[>..] = [];
    var pattern: i32     = 0;
    var speed:   i64     = 3;
    var phase:   i64     = 0;
    var anim_timer = gtk4::Timer { timer_id: 0 };
    render_canvas(ui.pic_canvas, ui.progress_phase, pixels, pattern, phase);

    // Seed starter tasks and scratchpad notes.
    add_task(ui.list_tasks, "Declarative rows via ui/task_row.blp", true, ui.lbl_task_stats);
    add_task(ui.list_tasks, "Edit scratchpad then close to test confirm dialog", false, ui.lbl_task_stats);
    let initial_notes = "Type here using your OS IME, or click \"Insert Unicode Sample\".";
    var close_dlg_open = false;
    var confirm_open_dlg_open = false;

    let _seeded_ok = ui.text_notes.set_textview_text(initial_notes);
    ui.text_notes.set_modified(false);
    sync_modified_ui(ui);
    update_text_stats(ui.text_notes, ui.lbl_text_stats);

    ui.main_window.present();

    var ev = default<gtk4::Event>();
    while true {
        let st = gtk4::poll_event(ev, -1);
        if st == gtk4::POLL_QUIT { break; }
        if st != gtk4::POLL_EVENT { continue; }

        if ev.kind == gtk4::EVENT_CLOSE_REQUESTED {
            request_close(ui, close_dlg_open);
            continue;
        }

        if ev.kind == gtk4::EVENT_TIMER && ev.tag == TAG_ANIM_TIMER {
            phase += speed;
            render_canvas(ui.pic_canvas, ui.progress_phase, pixels, pattern, phase);
            continue;
        }

        if ev.kind == gtk4::EVENT_ACTION {
            if ev.tag == TAG_ACT_ADD {
                handle_add_task(ui);
            } else if ev.tag == TAG_ACT_OPEN {
                if ui.text_notes.modified() {
                    if !confirm_open_dlg_open {
                        confirm_open_dlg_open = true;
                        ui.main_window.alert_choose(
                            "Discard unsaved changes?",
                            "Opening another file will discard your unsaved scratchpad edits.",
                            "Cancel\nDiscard & Open",
                            0,
                            0,
                            TAG_DLG_CONFIRM_OPEN,
                        );
                    }
                } else {
                    ui.main_window.file_open("Open Notes", TAG_DLG_OPEN);
                }
            } else if ev.tag == TAG_ACT_SAVE {
                ui.main_window.file_save("Save Notes", "notes.txt", TAG_DLG_SAVE);
            } else if ev.tag == TAG_ACT_ABOUT {
                ui.main_window.alert_choose(
                    "Goose + GTK4 Showcase",
                    "Zero Rust • Zero Browser • Native IME\nGIR-generated widgets, typed Blueprint UI, async dialogs, virtual ListView, and RGBA8 texture rendering.",
                    "OK",
                    0,
                    0,
                    TAG_DLG_ABOUT,
                );
            } else if ev.tag == TAG_ACT_QUIT {
                request_close(ui, close_dlg_open);
            }
            continue;
        }

        if ev.kind == gtk4::EVENT_DIALOG_RESULT {
            if ev.tag == TAG_DLG_CLOSE {
                close_dlg_open = false;
                if ev.int_val == 1 {
                    ui.main_window.force_close();
                }
            } else if ev.tag == TAG_DLG_CONFIRM_OPEN {
                confirm_open_dlg_open = false;
                if ev.int_val == 1 {
                    ui.main_window.file_open("Open Notes", TAG_DLG_OPEN);
                }
            } else if ev.tag == TAG_DLG_OPEN {
                if ev.int_val == -1 {
                    ui.lbl_text_stats.set_text(str("Cannot open: ", gtk4::event_str()));
                } else if ev.int_val == 1 {
                    let path = gtk4::event_str();
                    var loaded: u8[>..] = [];
                    if read_file(path, loaded) {
                        if ui.text_notes.set_textview_text(loaded) {
                            ui.text_notes.set_modified(false);
                            sync_modified_ui(ui);
                            update_text_stats(ui.text_notes, ui.lbl_text_stats);
                        } else {
                            ui.lbl_text_stats.set_text("Cannot open file: invalid UTF-8 or binary content");
                        }
                    } else {
                        ui.lbl_text_stats.set_text(str("Failed to open: ", path));
                    }
                }
            } else if ev.tag == TAG_DLG_SAVE {
                if ev.int_val == -1 {
                    ui.lbl_text_stats.set_text(str("Cannot save: ", gtk4::event_str()));
                } else if ev.int_val == 1 {
                    let path = gtk4::event_str();
                    let cur = ui.text_notes.textview_text();
                    if write_file_atomic(path, cur) {
                        ui.text_notes.set_modified(false);
                        sync_modified_ui(ui);
                    } else {
                        ui.lbl_text_stats.set_text(str("Failed to save: ", path));
                    }
                }
            }
            continue;
        }

        if ev.kind == gtk4::EVENT_SIGNAL {
            if ev.tag >= TAG_TASK_BASE {
                let offset = ev.tag - TAG_TASK_BASE;
                let task_id = offset / TAG_TASK_STRIDE;
                let base_tag = TAG_TASK_BASE + task_id * TAG_TASK_STRIDE;
                let rsig = task_row_gen::decode_signal(ev, base_tag);
                match rsig {
                    OnToggle p => { toggle_task(task_id, p.active, ui.lbl_task_stats); },
                    OnDelete => { remove_tasks(ui.list_tasks, ui.lbl_task_stats, false, task_id); },
                    Unknown => {},
                }
                continue;
            }

            let sig = ui_gen::decode_signal(ev, TAG_UI_BASE);
            match sig {
                OnAdd => { handle_add_task(ui); },
                OnClearDone => { remove_tasks(ui.list_tasks, ui.lbl_task_stats, true, 0); },
                OnUndo => { ui.text_notes.undo(); },
                OnRedo => { ui.text_notes.redo(); },
                OnInsertSample => {
                    let sample = "こんにちは世界 • 你好世界 • 안녕하세요\nGoose v2026.6 + GTK4 (Pango / HarfBuzz / OS IME)";
                    let _ok = ui.text_notes.insert_text(sample);
                    update_text_stats(ui.text_notes, ui.lbl_text_stats);
                },
                OnNotesChanged => {
                    update_text_stats(ui.text_notes, ui.lbl_text_stats);
                },
                OnNotesModified => {
                    sync_modified_ui(ui);
                },
                OnFontChanged p => {
                    var pt = p.value as i64;
                    if pt < 10 { pt = 10; }
                    if pt > 28 { pt = 28; }
                    apply_font_size(font_css, pt);
                },
                OnHighlightToggled p => {
                    if p.active {
                        ui.text_notes.add_class("notes-highlight");
                    } else {
                        ui.text_notes.remove_class("notes-highlight");
                    }
                },
                OnPopulateList => {
                    populate_virtual_list(store, ui.lbl_list_status);
                },
                OnClearList => {
                    store.clear_rows();
                    ui.lbl_list_status.set_text("0 rows");
                    ui.lbl_list_selected.set_text("List cleared.");
                },
                OnListActivate p => {
                    let idx = p.index as u32;
                    if idx < store.row_count() {
                        ui.lbl_list_selected.set_text(str("Activated: ", store.row_title_at(idx), " (row_id=", store.row_id_at(idx), ")"));
                    }
                },
                OnAnimateToggled p => {
                    if p.active {
                        if anim_timer.timer_id == 0 {
                            anim_timer = gtk4::timer_start(50, TAG_ANIM_TIMER);
                        }
                    } else {
                        gtk4::timer_stop(anim_timer);
                        anim_timer = gtk4::Timer { timer_id: 0 };
                    }
                },
                OnPatternChanged p => {
                    pattern = p.index;
                    render_canvas(ui.pic_canvas, ui.progress_phase, pixels, pattern, phase);
                },
                OnSpeedChanged p => {
                    speed = p.value as i64;
                    if speed < 1 { speed = 1; }
                },
                Unknown => {},
            }
        }
    }
}
