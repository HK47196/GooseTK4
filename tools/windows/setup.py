"""Fetch pinned tools and the MSYS2 UCRT64 SDK into the build tree."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
GOOSE = ("76a4b32b72f8af6e2dbe117a7bcb39318a95781c1f0292e27bc946a83702640b",
         "https://github.com/aardappel/goose/releases/download/v2026.6/goose-v2026.6-linux-x64.tar.gz")
HEADER = ("51234daf2f8fb52d4a18158175ed517ab5bfeeb5473c5448babf19f94ffbeccf",
          "https://raw.githubusercontent.com/aardappel/goose/v2026.6/src/runtime/goose.h")
LLVM = ("7f4e94c4c3a22644d55d161c15c3c0cb4aae2373a83af87e460bb8c0af7058be",
        "https://github.com/mstorsjo/llvm-mingw/releases/download/20261215/"
        "llvm-mingw-20261215-ucrt-ubuntu-22.04-x86_64.tar.xz")
MSYS = "https://repo.msys2.org/mingw/ucrt64/"


def fetch(cache, digest, url):
    path = cache / url.split("/")[-1]
    if path.exists() and sha256(path.read_bytes()).hexdigest() == digest:
        return path
    print("Downloading", path.name, flush=True)
    with TemporaryDirectory(dir=cache) as tmp:
        part = Path(tmp) / path.name
        run(["curl", "--proto", "=https", "-fsSL", "--retry", "3",
             "--connect-timeout", "20", "--max-time", "300", "-o", part, url], check=True)
        if sha256(part.read_bytes()).hexdigest() != digest:
            raise SystemExit(f"SHA-256 mismatch for {url}")
        part.replace(path)
    return path


def setup(build):
    cache = build / "downloads"
    cache.mkdir(parents=True, exist_ok=True)
    lock = (HERE / "packages.sha256").read_bytes()
    sdk = build / ("gtk-" + sha256(lock).hexdigest()[:16])
    llvm = build / ("llvm-" + LLVM[0][:16])
    goose = build / ("goose-" + GOOSE[0][:16])
    tasks = []
    for dest, package in [(llvm, LLVM), (goose, GOOSE)]:
        if not dest.exists():
            tasks.append((dest, [package]))
    if not sdk.exists():
        packages = [line.split() for line in lock.decode().splitlines()]
        tasks.append((sdk, [(digest, MSYS + name) for digest, name in packages]))

    with ThreadPoolExecutor(6) as pool:
        header = pool.submit(fetch, cache, *HEADER)
        downloads = {dest: [pool.submit(fetch, cache, *pair) for pair in pairs]
                     for dest, pairs in tasks}
        for dest, archives in downloads.items():
            with TemporaryDirectory(dir=build) as tmp:
                stage = Path(tmp) / "stage"
                stage.mkdir()
                for archive in archives:
                    args = ["ucrt64"] if dest == sdk else ["--strip-components", "1"]
                    run(["bsdtar", "-xf", archive.result(), "-C", stage, *args], check=True)
                stage.rename(dest)
    return goose, llvm, sdk, header.result()
