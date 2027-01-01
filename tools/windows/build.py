"""Build and stage Windows x64 GooseTK4 applications on Linux."""
import os
import platform
import re
import shlex
import shutil
import sys
from pathlib import Path
from subprocess import CalledProcessError, check_output, run
from tempfile import TemporaryDirectory

from setup import HERE, setup

ROOT = HERE.parents[1]
HELPERS = ("gspawn-win64-helper.exe", "gspawn-win64-helper-console.exe")
PROGRAMS = [
    ("showcase", "examples/showcase/app.goose", True),
    ("editor", "examples/editor/editor.goose", True),
    ("composer", "examples/composer/app.goose", True),
    ("test_worker_wake", "test/test_worker_wake.goose", False),
    ("test_runtime", "test/test_runtime.goose", False),
]


def programs():
    app = os.getenv("WINDOWS_APP")
    if not app:
        if os.getenv("WINDOWS_NAME"):
            raise SystemExit("WINDOWS_NAME requires WINDOWS_APP")
        return PROGRAMS
    name = os.getenv("WINDOWS_NAME") or Path(app).stem
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", name) or name.lower().endswith(".exe"):
        raise SystemExit("Use a simple filename without an extension for WINDOWS_NAME")
    # Windows treats a device name as reserved even with multiple extensions.
    if re.fullmatch(r"CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]", name.partition(".")[0].upper()):
        raise SystemExit(f"{name!r} is a reserved Windows device name. Choose another WINDOWS_NAME.")
    if name.lower() + ".exe" in HELPERS:
        raise SystemExit("WINDOWS_NAME conflicts with a GLib helper")
    if not Path(app).is_file():
        raise SystemExit(f"Missing WINDOWS_APP file: {app}")
    return [(name, app, True)]


def gtk_flags(sdk, option):
    # A .pc file can contain absolute /ucrt64 paths. Keep host search paths out
    # and apply the real sysroot after splitting so it can contain spaces.
    env = {"PATH": os.environ["PATH"], "PKG_CONFIG_LIBDIR": str(sdk / "ucrt64/lib/pkgconfig")}
    flags = check_output(["pkg-config", option, "gtk4 >= 4.12"], env=env, text=True)
    return [flag.replace("/ucrt64", str(sdk / "ucrt64")) for flag in shlex.split(flags)]


def compile_programs(targets, goose, llvm, sdk, header, work, bin_dir):
    cc = [llvm / "bin/x86_64-w64-mingw32-clang", "-O2"]
    includes = gtk_flags(sdk, "--cflags")
    libs = gtk_flags(sdk, "--libs")
    objects = []
    for src in sorted((ROOT / "src").glob("*.c")) + [ROOT / "gtk4_wake/src/gtk4_wake.c"]:
        obj = work / src.with_suffix(".o").name
        run([*cc, *includes, "-I", header.parent, "-c", src, "-o", obj], check=True)
        objects.append(obj)

    for name, main, gui in targets:
        print(f"Building {name}.exe", flush=True)
        source = work / (name + ".c")
        run([goose / "goose", "--standalone", "-o", source, main], check=True)
        # Match Goose's 64 MiB main thread stack. Keep stdout for integration tests.
        subsystem = "-mwindows" if gui else "-mconsole"
        run([*cc, subsystem, "-Wl,--stack,67108864", source, *objects, *libs,
             "-o", bin_dir / (name + ".exe")], check=True)


# OS imports seen in the pinned runtime. Fail on unknown DLLs instead of
# silently packaging an application that only works with MSYS2 on PATH.
SYSTEM_DLLS = set("""
advapi32 cfgmgr32 comctl32 comdlg32 crypt32 d3d11 d3d12 dcomp dnsapi dwmapi
dwrite dxgi gdi32 gdiplus hid imm32 iphlpapi kernel32 msimg32 ole32 opengl32
rpcrt4 setupapi shcore shell32 shlwapi user32 usp10 winmm ws2_32
""".split())


def copy_imports(llvm, prefix, bin_dir, loaders):
    available = {p.name.lower(): p for p in (prefix / "bin").glob("*.dll")}
    pending = [*bin_dir.glob("*.exe"), *loaders]
    seen = set()
    while pending:
        imports = check_output([llvm / "bin/llvm-readobj", "--coff-imports", *pending], text=True)
        pending = []
        for dll in re.findall(r"^  name: (\S+)", imports.lower(), re.M):
            if dll in seen or dll.startswith("api-ms-win-") or dll == "winspool.drv":
                continue
            seen.add(dll)
            if dll.removesuffix(".dll") in SYSTEM_DLLS:
                continue
            if dll not in available:
                raise SystemExit(f"Missing Windows dependency: {dll}")
            pending.append(shutil.copy2(available[dll], bin_dir))
    if "libgtk-4-1.dll" not in seen:
        raise SystemExit("No GTK4 imports found in the built programs")


def stage_runtime(goose, llvm, prefix, out):
    bin_dir = out / "bin"
    for helper in HELPERS:
        shutil.copy2(prefix / "bin" / helper, bin_dir)

    # The Windows query tool emits relative module names. Ship its output for
    # the pinned build and verify the modules so Linux builds never need Wine.
    pixbuf = Path("lib/gdk-pixbuf-2.0/2.10.0")
    loaders = list((prefix / pixbuf / "loaders").glob("*.dll"))
    cache = HERE / "loaders.cache"
    if set(re.findall(r"libpixbufloader-[\w-]+\.dll", cache.read_text())) != {p.name for p in loaders}:
        raise SystemExit("Update tools/windows/loaders.cache for this GdkPixbuf build")
    (out / pixbuf / "loaders").mkdir(parents=True)
    for loader in loaders:
        shutil.copy2(loader, out / pixbuf / "loaders")
    shutil.copy2(cache, out / pixbuf)
    copy_imports(llvm, prefix, bin_dir, loaders)

    for data in ("glib-2.0/schemas", "gtk-4.0", "icons", "libthai", "mime", "licenses"):
        shutil.copytree(prefix / "share" / data, out / "share" / data)
    licenses = out / "share/licenses"
    for name, base, file in [("Goose", goose, "LICENSE"), ("GooseTK4", ROOT, "LICENSE"),
                             ("LLVM-MinGW", llvm, "LICENSE.TXT")]:
        (licenses / name).mkdir()
        shutil.copy2(base / file, licenses / name)
    run(["glib-compile-schemas", "--strict", out / "share/glib-2.0/schemas"], check=True)
    run(["update-mime-database", out / "share/mime"], check=True,
        env={**os.environ, "XDG_DATA_DIRS": str(out / "share")})


def main(build):
    targets = programs()
    if platform.system() != "Linux" or platform.machine() != "x86_64":
        raise SystemExit("The pinned toolchain needs x86-64 Linux")
    tools = ["curl", "bsdtar", "pkg-config", "glib-compile-schemas", "update-mime-database"]
    missing = [tool for tool in tools if not shutil.which(tool)]
    if missing:
        raise SystemExit("Install host tools (docs/windows.md): " + ", ".join(missing))

    goose, llvm, sdk, header = setup(build / "windows")
    with TemporaryDirectory(dir=build) as tmp:
        work = Path(tmp)
        out = work / "win64"
        (out / "bin").mkdir(parents=True)
        compile_programs(targets, goose, llvm, sdk, header, work, out / "bin")
        stage_runtime(goose, llvm, sdk / "ucrt64", out)
        apps = ", ".join(name + ".exe" for name, _, gui in targets if gui)
        (out / "README.txt").write_text(
            "Extract the whole folder. Keep bin, lib and share together.\n"
            f"Open the bin folder to launch {apps}.\n"
        )
        # Only replace the previous build once every program and resource is ready.
        dest = build / "win64"
        if dest.exists():
            dest.rename(work / "previous")
        out.rename(dest)
    print(f"Windows bundle ready in {dest}")


if __name__ == "__main__":
    try:
        main(Path(sys.argv[1]).resolve())
    except (CalledProcessError, OSError) as error:
        sys.exit(str(error))
