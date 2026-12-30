# Architecture

## 1. Non-Reentrant Poll Loop

GTK signal callbacks run inside C (`src/gtk4_shim.c`), pack a fixed-size `gs_gtk4_event` (`kind`, `source`, `tag`, `int_val`, `f64_val`), and append it to a single growable `GQueue` (`g_events`). Goose drains events via `gtk4::poll_event(ev, timeout_ms)`, which returns:

- `POLL_QUIT` (0): shutdown or last non-hidden window closed.
- `POLL_EVENT` (1): one event written to `out`.
- `POLL_IDLE` (2): timeout elapsed with no events.
- `POLL_WAKE` (3): signaled from a worker thread via `gtk4_wake::signal(token)`.

Event kinds: `EVENT_SIGNAL`, `EVENT_WINDOW_CLOSE`, `EVENT_CLOSE_REQUESTED`, `EVENT_ACTION`, `EVENT_DIALOG_RESULT`, `EVENT_TIMER`.

High-frequency `TIMER` and `value-changed` events (identified via `GSignalInvocationHint` and `g_signal_name()`) coalesce in place inside `g_events` so slow UI frames do not build unbounded backlogs.

## 2. Once-Per-Process Lifecycle

GTK4 is process-global, so `gtk4` enforces a strict 3-state machine:

```
GS_STATE_UNINIT -> GS_STATE_ACTIVE -> GS_STATE_SHUTDOWN
```

- `gtk4::init()` returns a `linear App` token and aborts on re-entry or missing display.
- `gtk4::shutdown(app)` transitions to `SHUTDOWN`, clears `g_wake_token.alive = 0`, cancels in-flight async dialogs via `GCancellable`, removes all active timers, destroys every remaining toplevel from `gtk_window_get_toplevels()`, detaches registered `GtkCssProvider`s, drains teardown events (bounded), and frees internal tables.

For `close-request` vetoing (unsaved changes), `set_confirm_close(win, true, tag)` intercepts `close-request`, returns `TRUE`, and queues `EVENT_CLOSE_REQUESTED`. Once confirmed, `force_close(win)` either hides `hide-on-close` windows (preserving `confirm_close`) or releases the slot and calls `gtk_window_destroy(win)` directly.

## 3. Handle Table

GObjects exposed to Goose are stored in a dynamically growing O(1) free-list table (`g_slots`, starting at 256 and doubling up to 20-bit max `1,048,575`). Handles pack a slot index and generation counter into `u32`, rejecting stale or wrong-type handles safely at the C boundary.

Non-widget handles (`App`, `Builder`, `CssProvider`, `Timer`, `ListStore`) use distinct field names (`app_id`, `builder_id`, etc.) so generic `<W>` widget UFCS helpers cannot be called on them.

## 4. `GooseBuilderScope` & Typelib Codegen

`tools/gtk_codegen.goose` (paired with `tools/gtk_codegen.build`, which maps `libgirepository-2.0`, `libgobject-2.0`, and `libglib-2.0` via Goose's `extern "lib"` blocks and `stdlib/ffi.goose`) runs directly under TinyCC JIT and queries binary `*.typelib` files lazily without parsing `.gir` XML or `dlopen`-ing `libgtk-4.so`. It has two subcommands:

- `api`: validates all 28 widget classes and 82 methods against `Gtk-4.0.typelib`, emitting `src/gtk4_gen.c` and `gen_widgets.goose`.
- `ui`: parses compiled GTK4 `.ui` XML (from Blueprint `.blp`) with a minimal streaming scanner, walks transitive typelib dependencies (`Gdk`, `Gsk`, `Gio`, `GObject`, etc.) registered with `GI_REPOSITORY_LOAD_FLAG_LAZY`, verifies classes, inherited/interface/detailed signals, canonical `notify::` property names, strict return types (`none` or `gboolean` only), rejects `<closure>`, checks Goose identifier rules and collision freedom, and emits a typed module with `embed_file(...)`, signal enum, `decode_signal`, handle struct, `load(tag_offset)`, and `release(ui)`.

At runtime, `GooseBuilderScope` maps handler names to event tags via a `GHashTable` and watches closures with `g_object_watch_closure` when `object != NULL`.

## 5. Subsystems

- **Virtualized `ListView`**: `GooseRowItem` + `GListStore` + `GtkListView` for large scrolling lists without realizing every row widget.
- **`TextView`**: UTF-8 text get/set/insert, `line_count`, built-in `TextBuffer` `modified` flag, `undo`/`redo`, `cursor_line_col`, `select_range`, `replace_selection`, single-step undoable `replace_all_text`, and `set_wrap`.
- **`Picture`**: checked-overflow RGBA8 `GdkMemoryTexture` upload.
- **Async dialogs**: `GtkAlertDialog` and deduplicated `GtkFileDialog` distinguish user dismissal/cancellation (`0`) from real `GError` or non-local `NULL` paths (`-1` with error message).

## 6. Worker Wakeups (`gtk4_wake`)

Because `gtk4.build` sets `main_thread_only = true`, Goose forbids calling `gtk4::*` from `thread_fn` workers. `gtk4_wake/` is a separate package without `main_thread_only` that links only `glib-2.0`.

Workers receive an opaque `u64` token from `gtk4::wake_token()` on the main thread, push typed results via Goose's `qput`, and call `gtk4_wake::signal(tok)`. The C helper checks `g_atomic_int_get(&tok->alive)`, sets `pending = 1`, and calls `g_main_context_wakeup(tok->ctx)` so `poll_event` returns `POLL_WAKE` immediately.

`gtk4.build` includes `exclude = ["examples", "test", "tools", "gtk4_wake"];` so TinyCC JIT symbol extraction scans only the `gtk4` package's own `.goose` files.
