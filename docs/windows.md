# Cross-compiling for Windows

Run these commands in the GooseTK4 checkout on **x86-64 Linux**. The output
targets 64-bit Windows with the Universal C Runtime (UCRT).

```sh
make windows          # runnable directory in build/win64/
make package-windows  # builds the directory and writes build/win64.zip
```

Either target works from a fresh checkout. On Windows, extract the whole ZIP,
keep `bin`, `lib` and `share` together, and open `win64/bin/showcase.exe`,
`editor.exe` or `composer.exe`. GTK and its DLLs are included.

## Linux host tools

The pinned Linux Goose compiler needs **glibc 2.35 or newer** and **libstdc++
with the `GLIBCXX_3.4.30` symbol version** (available since
[GCC 12.1](https://gcc.gnu.org/onlinedocs/libstdc++/manual/abi.html)).

You also need Python 3.10 or newer, GNU Make, curl,
bsdtar with Zstandard support, pkg-config, glib-compile-schemas and
update-mime-database. The build checks for missing utilities before downloading.
If needed, install the host packages with one of the following commands.

```sh
# Debian or Ubuntu
sudo apt install make python3 curl ca-certificates libarchive-tools pkg-config libglib2.0-bin shared-mime-info

# Arch Linux
sudo pacman -S --needed make python curl ca-certificates libarchive pkgconf glib2 shared-mime-info
```

Setup runs as your user. It downloads about 151 MiB and uses around 1.3 GiB
of disk space including the extracted tools, SDK and outputs. It uses the
committed generated sources and UI files. Wine, Windows, Visual Studio, a
native GTK development installation and a preinstalled Goose compiler are
all optional for these targets. After changing the binding generator or
Blueprint files, run [the native `make codegen` workflow](../README.md#quickstart)
on Linux first.

## Package your own application

```sh
make package-windows WINDOWS_APP=../notes/main.goose WINDOWS_NAME=Notes
```

This builds just `win64/bin/Notes.exe` and its runtime. The name defaults to the
source filename without `.goose`. Both targets accept the same variables.
If the part before the first dot is a [reserved Windows device name](https://learn.microsoft.com/en-us/windows/win32/fileio/naming-a-file#naming-conventions)
such as `Aux` or `COM1`, set `WINDOWS_NAME` to a different name.
Paths are relative to the GooseTK4 checkout. Import this checkout in the
application, for example `import gtk4 from "../GooseTK4";` when `notes` and
`GooseTK4` are sibling directories.

The script compiles this checkout's C sources and `gtk4_wake`. Use matching
Goose sources. Other packages with native build steps, additional files
loaded at runtime and optional multimedia plugins need separate integration.
Each successful build replaces `build/win64/`. Only `make package-windows`
refreshes the ZIP. Save any bundle you want to keep before the next build.

## How setup works

- [setup.py](../tools/windows/setup.py) pins the Linux [Goose v2026.6 release](https://github.com/aardappel/goose/releases/tag/v2026.6),
  the matching `goose.h`, and [LLVM-MinGW with Clang and LLD](https://github.com/mstorsjo/llvm-mingw/releases/tag/20261215).
  These tools are independent of the native Makefile's `GOOSE` and `CC` settings.
- [packages.sha256](../tools/windows/packages.sha256) pins the exact
  [MSYS2 UCRT64](https://repo.msys2.org/mingw/ucrt64/) archives for GTK 4.24.2,
  development files and runtime dependencies. Setup verifies SHA-256 digests
  before extracting archives. The extracted SDK and tools are cached under
  `build/windows/` by version.
- [build.py](../tools/windows/build.py) emits standalone C on Linux, queries
  the Windows pkg-config files and compiles the application and shims with
  LLVM-MinGW. GUI programs use the Windows subsystem. The two integration
  tests keep their console output.
- The script follows PE imports recursively, including the image loaders
  and GLib helpers. It copies the required DLLs and data, compiles GLib schemas
  and the MIME database, and puts license files in `share/licenses/`.

For an offline build, copy the full `build/windows/downloads/` directory from
a successful build into the same location on the offline machine. This covers
the pinned toolchain and GTK dependencies. Pre-fetch any remote Goose imports
your own program needs separately. To rebuild a damaged SDK, remove its
`build/windows/gtk-*` directory and rerun Make with the cached downloads.
`make clean` removes the entire build tree including the download cache.

## Verify the default bundle

Run `python3 -B -m unittest discover -s tools/windows` to check application
naming without downloading the toolchain.

Run both console tests in an interactive Windows session from the extracted
`win64/bin` directory. The runtime test uses the clipboard. To test under
Wine on a private Linux display, use a disposable Wine prefix and Xvfb.

```sh
make package-windows
python3 -m zipfile -t build/win64.zip
export WINEPREFIX="$PWD/build/wine-test"
xvfb-run -a sh -ec 'wine build/win64/bin/test_worker_wake.exe && wine build/win64/bin/test_runtime.exe'
```

Look for `WORKER_WAKE_OK result=42` and `RUNTIME_OK`. Launch the three GUI
programs to check window creation, icons and file dialogs on Windows.

## Updating the pins

Update the release URLs and SHA-256 digests in setup.py together. Keep the
Goose runtime header at the compiler's tag. For MSYS2 updates, use the
filenames and SHA-256 values from the same UCRT64 repository snapshot.
Run both targets from a clean cache and verify the resulting archive.

When GdkPixbuf changes, regenerate [loaders.cache](../tools/windows/loaders.cache)
by running the matching SDK's `ucrt64/bin/gdk-pixbuf-query-loaders.exe` on
Windows or under Wine. Capture stdout, remove the machine-specific
`# LoaderDir` comment and retain the relative module paths. The build checks
that this list matches the packaged DLLs.
