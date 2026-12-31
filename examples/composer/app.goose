// A runtime-built scratchpad. File names and image sizes stay local.
import std;
import gtk4 from "../..";

let ATTACH:   i32 = 1;
let FOLDER:   i32 = 2;
let IMAGE:    i32 = 3;
let COPY:     i32 = 4;
let TOGGLE:   i32 = 5;
let SEND:     i32 = 6;
let UP:       i32 = 7;
let DOWN:     i32 = 8;
let CHOOSE:   i32 = 9;
let DISMISS:  i32 = 10;
let CLICK:    i32 = 11;
let RESIZED:  i32 = 12;
let SCROLLED: i32 = 13;
let HELP:     i32 = 14;
let DROP:     i32 = 15;
let REMOVE:   i32 = 100;

fn button(parent: gtk4::Box, title: const u8[:], tag: i32) -> gtk4::Button {
    let btn = gtk4::button_new(title);
    let _click = btn.on_clicked(tag);
    parent.append_widget(btn.as_widget());
    return btn;
}

fn add_row(rows: gtk4::Box, text: const u8[:]) {
    let btn = button(rows, "", REMOVE);
    let lbl = gtk4::label_new(text);
    lbl.set_xalign(0.0);
    lbl.set_wrap(true);
    lbl.set_wrap_mode(gtk4::WRAP_WORD_CHAR);
    btn.set_child(lbl.as_widget());
    lbl.release_widget();
    btn.set_tooltip("Remove this item");
    btn.set_focusable(false);
    btn.add_class("note");
}

fn inside(target: gtk4::Widget, box: gtk4::Widget) -> bool {
    return target.widget_id == box.widget_id || target.is_ancestor(box);
}

fn main() {
    let app = gtk4::init();
    defer gtk4::shutdown(app);
    gtk4::set_app_id("dev.goose.scratchpad", "GooseTK4 Scratchpad");
    let _style = gtk4::load_css(embed_file("style.css"));
    let win = gtk4::window_new();
    win.set_title("GooseTK4 · Scratchpad");
    win.set_default_size(640, 540);
    let root = gtk4::box_new(gtk4::ORIENTATION_VERTICAL, 12);
    root.add_class("pad");
    win.set_child(root.as_widget());

    let bar = gtk4::box_new(gtk4::ORIENTATION_HORIZONTAL, 8);
    root.append_widget(bar.as_widget());
    let title = gtk4::label_new("Scratchpad");
    title.set_xalign(0.0);
    title.set_hexpand(true);
    title.add_class("title");
    bar.append_widget(title.as_widget());
    let toggle = button(bar, "Actions  Ctrl+P", TOGGLE);
    let menu = gtk4::menu_button_new();
    let pop = gtk4::popover_new();
    let tips = gtk4::label_new();
    tips.set_markup("Drop files or paste an image.\nClick any row to remove it.\n<a href=\"local:keys\">Show shortcuts</a>");
    let _link = tips.on_activate_link(true, HELP);
    pop.set_child(tips.as_widget());
    menu.set_popover(pop);
    bar.append_widget(menu.as_widget());

    let host = gtk4::overlay_new();
    host.set_vexpand(true);
    root.append_widget(host.as_widget());
    let scroll = gtk4::scrolled_window_new();
    scroll.set_policy(gtk4::POLICY_NEVER, gtk4::POLICY_AUTOMATIC);
    host.set_child(scroll.as_widget());
    let rows = gtk4::box_new(gtk4::ORIENTATION_VERTICAL, 6);
    scroll.set_child(rows.as_widget());
    let adj = scroll.vadjustment();
    let _resize = adj.on_changed(RESIZED);
    let _move = adj.on_value_changed(SCROLLED);
    var follow = true;
    var anchor = default<gtk4::Widget>();
    var offset: f64 = 0.0;
    add_row(rows, "Write a note below or drop a file here. Click a row to remove it.");

    let panel = gtk4::box_new(gtk4::ORIENTATION_VERTICAL, 4);
    panel.add_class("actions");
    panel.set_halign(gtk4::ALIGN_END);
    panel.set_valign(gtk4::ALIGN_START);
    host.add_overlay(panel.as_widget());
    let options = [button(panel, "Attach files", ATTACH), button(panel, "Choose folder", FOLDER),
                   button(panel, "Paste image", IMAGE), button(panel, "Copy draft", COPY)];
    var selected: i64 = 0;
    options[0].add_class("suggested-action");
    panel.set_visible(false);

    let editor = gtk4::text_view_new();
    editor.set_wrap(true);
    editor.set_size_request(-1, 88);
    let draft = gtk4::scrolled_window_new();
    draft.set_size_request(-1, 100);
    draft.set_child(editor.as_widget());
    root.append_widget(draft.as_widget());
    let footer = gtk4::box_new(gtk4::ORIENTATION_HORIZONTAL, 8);
    root.append_widget(footer.as_widget());
    let status = gtk4::label_new("Enter to add  ·  Shift+Enter for a new line");
    status.set_xalign(0.0);
    status.set_hexpand(true);
    status.set_ellipsize(gtk4::ELLIPSIZE_END);
    footer.append_widget(status.as_widget());
    let send = button(footer, "Add note", SEND);
    send.add_class("suggested-action");

    let keys = win.key_controller(gtk4::PHASE_CAPTURE);
    let _drop = win.on_file_drop(gtk4::PHASE_CAPTURE, DROP);
    let _press = win.on_pressed(gtk4::PHASE_CAPTURE, CLICK);
    assert(keys.add_key_rule(gtk4::KeyRule { keyval: 'p', required: gtk4::MOD_CONTROL, .. }, TOGGLE));
    assert(keys.add_key_rule(gtk4::KeyRule { keyval: 'v', required: gtk4::MOD_CONTROL,
        require_texture: true, focused: editor.as_widget(), .. }, IMAGE));
    let menu_keys = [gtk4::KEY_UP, gtk4::KEY_DOWN, gtk4::KEY_RETURN, gtk4::KEY_KP_ENTER, gtk4::KEY_ESCAPE];
    let tags = [UP, DOWN, CHOOSE, CHOOSE, DISMISS];
    for key, i in menu_keys {
        assert(keys.add_key_rule(gtk4::KeyRule { keyval: key, mapped: panel.as_widget(), filter_ime: true, .. }, tags[i]));
    }
    for key in [gtk4::KEY_RETURN, gtk4::KEY_KP_ENTER] {
        assert(keys.add_key_rule(gtk4::KeyRule { keyval: key, forbidden: gtk4::MOD_SHIFT,
            focused: editor.as_widget(), filter_ime: true, .. }, SEND));
    }
    win.present();
    let _focus = editor.grab_focus();
    var ev = default<gtk4::Event>();
    while true {
        let st = gtk4::poll_event(ev, -1);
        if st == gtk4::POLL_QUIT { break; }
        if st != gtk4::POLL_EVENT { continue; }
        if ev.kind == gtk4::EVENT_DIALOG_RESULT || ev.kind == gtk4::EVENT_DROP {
            if ev.int_val < 0 { status.set_text(gtk4::event_str()); }
            for i in (gtk4::event_path_count() as i64) {
                let path = gtk4::event_path_display(i as u32);
                add_row(rows, path);
            }
            continue;
        }
        if ev.kind == gtk4::EVENT_CLIPBOARD {
            if ev.int_val == 1 {
                add_row(rows, str("Clipboard image  ·  ", gtk4::event_bytes().len, " PNG bytes"));
            } else if ev.int_val < 0 {
                status.set_text(gtk4::event_str());
            }
            continue;
        }
        if ev.kind == gtk4::EVENT_CLICK {
            let target = gtk4::event_pointer().target;
            if !inside(target, panel.as_widget()) && !inside(target, toggle.as_widget()) {
                panel.set_visible(false);
            }
            continue;
        }
        if ev.kind != gtk4::EVENT_KEY && ev.kind != gtk4::EVENT_SIGNAL { continue; }
        var action = ev.tag;
        if action == SCROLLED {
            let y = adj.value();
            follow = adj.upper() - adj.page_size() - y < 8.0;
            if !follow {
                anchor = rows.first_child();
                while anchor.is_valid() {
                    let rect, ok = anchor.compute_bounds(rows);
                    if ok && (rect.y + rect.height) > y {
                        offset = y - rect.y;
                        break;
                    }
                    anchor = anchor.next_sibling();
                }
            }
        } else if action == RESIZED {
            if follow {
                adj.set_value(max(0.0, adj.upper() - adj.page_size()));
            } else if anchor.is_valid() {
                let rect, ok = anchor.compute_bounds(rows);
                if ok { adj.set_value(rect.y + offset); }
            }
        } else if action == REMOVE {
            let row = gtk4::Widget { widget_id: ev.source };
            rows.remove_widget(row);
            row.release_widget();
        } else if action == HELP {
            status.set_text("Ctrl+P actions  ·  ↑ ↓ select  ·  Esc dismiss  ·  Ctrl+V paste");
            pop.popdown();
        } else if action == TOGGLE {
            panel.set_visible(!panel.visible());
        } else if action == UP || action == DOWN {
            options[selected].remove_class("suggested-action");
            selected = (selected + (if action == UP { -1 } else { 1 })) % options.len;
            options[selected].add_class("suggested-action");
        } else {
            if action == CHOOSE { action = 1 + (selected as i32); }
            panel.set_visible(false);
            if action == ATTACH {
                win.file_open_multiple("Attach files", ATTACH);
            } else if action == FOLDER {
                win.select_folder("Choose folder", FOLDER);
            } else if action == IMAGE {
                win.clipboard_read_texture(IMAGE);
            } else if action == COPY {
                if win.clipboard_set_text(editor.textview_text()) { status.set_text("Draft copied"); }
            } else if action == SEND {
                let text = editor.textview_text();
                if text.len > 0 {
                    add_row(rows, text);
                    let _cleared = editor.set_textview_text("");
                }
            }
            let _again = editor.grab_focus();
        }
    }
}
