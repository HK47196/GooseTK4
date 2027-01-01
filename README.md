# gtk4

A thin, non-reentrant **GTK4** package for [Goose](https://github.com/aardappel/goose) `v2026.6`, paired with a Goose-native binary-`.typelib` code generator (`tools/gtk_codegen.goose` via `libgirepository-2.0`) and a thread-safe worker-wakeup companion package (`gtk4_wake`).

- **Portable system-library discovery** via CMake + `pkg-config` (`gtk4.build` / `CMakeLists.txt`), with zero hardcoded distro paths.
- **29 typed widget structs & 109 GIR-verified methods** generated from `Gtk-4.0.typelib` via `tools/gtk_codegen.goose` (runs under TinyCC JIT with no Python or C shim).
- **Non-reentrant event loop**: GTK callbacks enqueue into a coalescing C queue polled from Goose—callbacks never re-enter Goose.
- **Once-per-process lifecycle**: `UNINIT -> ACTIVE -> SHUTDOWN`, rejecting re-entry cleanly.
- **AOT & TinyCC JIT**: runs both via `goose build` and `goose file.goose` (~15 ms startup).

See the [runtime API guide](docs/runtime.md) for widget construction, input policies, file dialogs, clipboard data and TextView editing. The [scratchpad example](examples/composer/app.goose) combines them in a single polling loop. See [architecture](docs/architecture.md) for design details.

## Windows builds from Linux

On x86-64 Linux, run `make windows` for a runnable Windows x64 directory or
`make package-windows` for **`build/win64.zip`**. Both targets download a pinned
Goose compiler, LLVM-MinGW and GTK4 into the build tree. Extract the whole ZIP
on Windows and run `win64/bin/showcase.exe`, `editor.exe` or `composer.exe`.

See [Cross-compiling for Windows](docs/windows.md) for Linux host tools, packaging
your own application, offline builds and smoke tests.

## Native build prerequisites

- Goose `v2026.6` (auto-detected at `../goose-v2026.6-linux-x64/goose` or on `PATH`)
- GTK4 (>= 4.12) development headers and binary typelibs (`Gtk-4.0.typelib`, `libgirepository-2.0.so.0`, GLib >= 2.80)
- `cmake` (>= 3.20), `pkg-config`, `glib-2.0`, `gobject-2.0`, `gio-2.0`, `pango`, and a C99 compiler
- `blueprint-compiler` (for `make codegen`)

## Quickstart

```bash
cd gtk4

make test          # source, formatting, queue, codegen, FFI and UI checks
GDK_BACKEND=x11 xvfb-run -a make test-runtime  # isolated display and clipboard
make build         # AOT examples and runtime tests in build/
make codegen       # regenerate C/Goose widget API and Blueprint UI bindings

# Run examples via TinyCC JIT
make run-composer
make run-showcase
make run-editor

# Or run the AOT binaries directly
./build/composer
./build/showcase
./build/editor path/to/file.txt
./build/test_worker_wake
```

The runtime tests write to the display clipboard. Keep `GDK_BACKEND=x11` in the Xvfb command so GTK uses the private display even when a desktop Wayland session is available.

> Inside a sandbox without access to `~/.goose`, pass `GOOSE_HOME=/tmp/goose_home` to `make`.

## Using from Another Goose Program

Declare the package by path in your root `.goose` file:

```goose
import gtk4 from "./path/to/gtk4";
```

If a `thread_fn` worker needs to wake the GTK poll loop, also declare the companion package (which omits `main_thread_only` and links only `glib-2.0`):

```goose
import gtk4_wake from "./path/to/gtk4/gtk4_wake";
```

## Layout

| Path | Description |
| --- | --- |
| `gtk4.goose` | Package entry (`namespace gtk4;`): lifecycle, poll loop, dialogs, builders, `ListStore`, `TextView`, `Picture`, timers |
| `gtk4.build`, `CMakeLists.txt` | Package sidecar (`cmake_target = "goose_gtk4"`, `main_thread_only = true`, `exclude = ["examples", "test", "tools", "gtk4_wake"]`) and `FindPkgConfig` build for `gtk4` |
| `runtime.goose`, `input.goose` | Constructors, editing, adjustments, tagged signals and synchronous input policies |
| `gen_widgets.goose` | Generated 29 widget handle structs and 109 GIR-verified methods |
| `src/` | C shim, input controllers, runtime widget helpers, data transfers and generated widget wrappers |
| `gtk4_wake/` | Companion package (`gtk4_wake.build`, `CMakeLists.txt` via `pkg-config` for `glib-2.0`) allowing `thread_fn` workers to call `gtk4_wake::signal(tok)` |
| `tools/gtk_codegen.goose`, `tools/gtk_codegen.build` | Pure-Goose `girepository-2.0` typelib validator & generator (`api` and `ui` subcommands, runs under TinyCC JIT) |
| `docs/architecture.md` | Design notes: poll queue, handles, lifecycle, codegen, threading |
| `examples/composer/` | Runtime scratchpad with a picker, removable rows, clipboard and file drops |
| `examples/showcase/` | 3-tab showcase (Tasks, IME scratchpad, 5,000-row virtual `ListView`, animated RGBA8 `Picture`) |
| `examples/editor/` | Standalone **Goose Editor** (CLI file open, atomic save, Undo/Redo, Find & Replace, themes, zoom) |
| `test/test_codegen.goose`, `test/test_codegen.build` | Pure-Goose codegen sync, FFI symbol parity, and positive/negative UI validation tests |
| `test/native/`, `test/test_runtime.goose` | Queue, GTK signal, lifetime and integration tests |
| `test/test_worker_wake.goose` | End-to-end `thread_fn` + `gtk4_wake` prompt-wakeup test |

## License

Licensed under the [Mozilla Public License 2.0](LICENSE) (`MPL-2.0`). GTK4 and GLib are dynamically linked and remain under their own licenses (`LGPL-2.1-or-later`).
