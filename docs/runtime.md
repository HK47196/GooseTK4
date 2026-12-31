# Building GTK interfaces at runtime

The [scratchpad](../examples/composer/app.goose) combines a keyboard picker, a growing list of removable notes, a help popover, file selection, file drops and image paste. Start it with `make run-composer`. Press Ctrl+P, move with the arrow keys, then press Enter or Escape.

## Creating a widget

```goose
import gtk4 from "./path/to/gtk4";

fn main() {
    let app = gtk4::init();
    defer gtk4::shutdown(app);
    let win = gtk4::window_new();
    let btn = gtk4::button_new("Close");
    win.set_child(btn.as_widget());
    let click = btn.on_clicked(10);
    win.present();
    var ev = default<gtk4::Event>();
    while true {
        let status = gtk4::poll_event(ev, -1);
        if status == gtk4::POLL_QUIT { break; }
        if status == gtk4::POLL_EVENT && ev.kind == gtk4::EVENT_SIGNAL && ev.tag == 10 {
            click.disconnect();
            win.force_close();
        }
    }
}
```

- Constructors include `window_new()`, `box_new(orientation, spacing)`, `grid_new()`, `button_new([label])`, `label_new([text])`, `entry_new()`, `text_view_new()`, `scrolled_window_new()`, `overlay_new()`, `menu_button_new()` and `popover_new()`. Optional arguments are shown in brackets. Orientation constants are `ORIENTATION_HORIZONTAL` and `ORIENTATION_VERTICAL`.
- A constructed widget or Builder object has a registered handle. Removing a widget from its parent drops the parent's reference. Call `release_widget()` when finished with its handle. Releasing a window destroys it. Shutdown cleans up remaining registrations.
- `first_child()`, `next_sibling()`, `child()` on Button, `pick(x, y)` and the picked target of a click return borrowed aliases. Do not release them. They may share your original handle. Check `is_valid()` after removing widgets or polling again. The ID is zero for a missing widget.
- `on_signal(name, tag)` connects a named void signal, including detailed signals like `notify::sensitive`. Check `connection_id != 0` for success. Unknown signals, invalid notification properties and signals requiring return values are rejected. The existing Builder marshaller extracts common widget values and the first supported scalar or string parameter.
- `on_clicked(button, tag)` and `on_changed(entry, tag)` are typed shortcuts. The entry helper coalesces successive changes. Read the latest text with `entry.text()`. Each registration has its own `Connection`. Use `set_enabled(false)` to pause or `disconnect()` to detach. Releasing the owner detaches automatically. Disconnecting stops future callbacks. Already queued events can still arrive until the owner is released.

## Reading events

The packed `Event` fields and existing event IDs are unchanged. The tables below describe new operations. `source` is the initiating widget or adjustment ID. `tag` is the integer supplied at registration or request time. Choose distinct tags when requests can overlap.

| Kind | Operation | What to read |
| --- | --- | --- |
| `EVENT_SIGNAL` | Clicks, text notifications, layout changes, named signals | Read the widget's current state. Adjustment notifications carry the value in `f64_val`. Link events carry the URI in `event_str()`. |
| `EVENT_DIALOG_RESULT` | File and folder dialogs | Status in `int_val`. On success use `event_path_count()` and `event_path(i)`. Single paths are also in `event_str()`. Alert choice indices retain their existing meaning. |
| `EVENT_CLIPBOARD` | Async text or image read | Status in `int_val`. Text in `event_str()` or PNG data in `event_bytes()`. |
| `EVENT_KEY` | Matching rule | `event_key()` contains the original `keyval`, hardware `keycode` and `modifiers` mask. |
| `EVENT_CLICK` | Gesture pressed | `int_val` counts presses. `event_pointer()` contains `x`, `y`, `button` and the picked `target`. |
| `EVENT_DROP` | Accepted file list | Read the paths and `event_pointer().x` and `.y`. |

Payload accessors copy the last successfully polled event's data into Goose. The next `POLL_EVENT` replaces the native payload. `POLL_IDLE` and `POLL_WAKE` preserve it. An absent byte array, string or out-of-bounds path reads as empty. Paths use zero-based indices and preserve native filesystem bytes including newlines. Use `event_path_display(i)` for a UTF-8 label. Keep `event_path(i)` for filesystem operations because display conversion can replace invalid bytes.

File dialogs and clipboard reads use `1` for success, `0` for cancellation and `-1` for an error with a message in `event_str()`. Empty clipboard text is a valid success. Releasing the source or shutting down suppresses pending results.

## Files and clipboard

- Call `win.file_open_multiple(title, tag)` or `win.select_folder(title, tag)`. To start in a particular folder, insert a local folder path immediately before the tag. The same overloads exist for `file_open` and `file_save`, with the save name preceding the folder. An empty folder uses GTK's default. Pass `default<gtk4::Window>()` for a parentless dialog. Its result carries source ID zero. Stale nonzero window handles are rejected.
- `w.on_file_drop(phase, tag)` accepts local file lists using the copy action. A batch containing a non-local path fails as a whole. A failed drop returns false to GTK and sends no event. Successful drops and selections deliver one ordered list per operation. The binding does not open, upload or inspect files.
- Use `w.clipboard_has_text()`, `w.clipboard_has_texture()` or `w.clipboard_has_mime(mime)` for format checks. `clipboard_set_text(text)` returns a boolean. `clipboard_read_text(tag)` and `clipboard_read_texture(tag)` complete asynchronously. PNG encoding happens in the GTK completion callback. Large images can delay the next poll.

## Handling input before polling

GTK needs a return value during signal emission. Install policies before the next poll. The C handlers use the active rules and current GTK state. Goose receives an event after the decision.

```goose
let keys = win.key_controller(gtk4::PHASE_CAPTURE);
let enter = gtk4::KeyRule {
    keyval: gtk4::KEY_RETURN,
    forbidden: gtk4::MOD_SHIFT,
    focused: editor.as_widget(),
    filter_ime: true,
    ..
};
assert(keys.add_key_rule(enter, 20));
keys.set_key_enabled(20, false);
```

The first enabled match wins. The keyval comparison folds case. Use `required` and `forbidden` modifier masks to distinguish shortcuts. A zero widget ID skips the corresponding `mapped` or `focused` check. Set `require_texture` for image-only paste shortcuts. Matched keys are consumed by default. Use `consume: false` to observe and propagate. Unmatched keys propagate. `set_key_enabled(tag, enabled)` controls all rules sharing that tag. `clear_key_rules()` removes them all.

Set `filter_ime: true` on consuming capture rules to give the focused TextView's input method first chance to handle the key. For example, Enter can commit a candidate without queuing a submit event. This option defaults to false. Observing rules leave input method processing to GTK.

`w.on_pressed(phase, tag)` observes all mouse buttons. The target is picked during the callback in the controller widget's coordinate system. Check both equality and `target.is_ancestor(container.as_widget())` for an inside click. Controllers support `set_propagation_phase` with `PHASE_CAPTURE`, `PHASE_TARGET`, `PHASE_BUBBLE` and `PHASE_NONE`.

`label.on_activate_link(handled, tag)` queues the URI. Pass true to suppress the default action. `overlay.center_overlay(child, max_width)` centers a previously added overlay child horizontally at full height. Width is capped at the configured value and recomputed during allocation. Other children use GTK layout. These two policies replace earlier registrations for the same label or overlay child.

## Layout, scrolling and rich text

- Use `set_child(widget)` on windows, scrolled windows, buttons, popovers and overlays. Use `menu.set_popover(pop)` for menu buttons and `add_overlay(widget)` or `remove_overlay(widget)` for overlay children. Grid offers `attach(widget, column, row, width, height)` and `set_column_homogeneous(bool)`.
- Use `set_halign`, `set_valign`, `set_focusable`, `mapped`, `has_focus`, `width` and `height`. `let rect, ok = child.compute_bounds(target);` returns a rectangle in target coordinates. Check `ok` before using `x`, `y`, `width` and `height`.
- Labels expose `set_lines`, `set_max_width_chars`, `set_ellipsize` and `set_wrap_mode`. The [runtime module](../runtime.goose) defines the `ALIGN_*`, `ELLIPSIZE_*`, `WRAP_*` and `POLICY_*` constants.
- ScrolledWindow exposes `set_policy`, `set_propagate_natural_height`, `set_max_content_height`, `hadjustment()` and `vadjustment()`. Adjustment handles are shared per object. Call `release_adjustment()` once when all aliases are finished. Use `value()`, `set_value(y)`, `upper()`, `page_size()` and `clamp_page(start, end)`. Register `on_changed(tag)` for range changes and `on_value_changed(tag)` for position changes.
- TextView uses zero-based character offsets with exclusive range ends. `set_cursor_offset` clamps to the buffer and clears selection. `cursor_offset()` reads the insertion mark. `text_range(start, end)` returns empty for invalid ranges. `replace_range(start, end, text)` rejects invalid ranges, embedded NUL and malformed UTF-8. It moves the cursor after the inserted text. Pair `begin_user_action()` with `end_user_action()` to group several edits for undo. `insert_markup(markup)` validates Pango markup and inserts it at the cursor.
- `on_text_changed(tag)` and `on_cursor_changed(tag)` each replace the previous registration of their kind on the view. They follow the buffer in use at registration time. Changes coalesce per source, notification kind and tag. Read the current text and cursor when processing the event.
