"""Build deterministic releases from an explicit list, excluding device and local files."""
from hashlib import sha256
from pathlib import Path
import re
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
PLUGIN = "substackapp.koplugin"
RUNTIME = (
    "_meta.lua", "main.lua", "substackapp_api.lua", "substackapp_client.lua",
    "substackapp_bookmarks.lua", "substackapp_db.lua", "substackapp_feed.lua", "substackapp_native.lua", "substackapp_utils.lua",
    "substackapp_history.lua", "substackapp_qr.lua",
    "substackapp_gallery.lua", "substackapp_media.lua", "substackapp_social.lua", "substackapp_home.lua", "substackapp_demo.lua", "substackapp_jobs.lua", "LICENSE.txt",
)
DOCS = ("README.md", "CREDITS.md")
SOURCE = (
    "assets/screenshots/gallery-feed.png", "assets/screenshots/gallery-first.png", "assets/screenshots/gallery-fourth.png",
    "assets/screenshots/home.png", "assets/screenshots/reader.png", "assets/screenshots/saved.png",
    "assets/screenshots/tools.png", "assets/screenshots/welcome.png", "assets/screenshots/demo.png",
    "assets/screenshots/options.png", "assets/screenshots/connect.png", "assets/screenshots/preferences.png",
    ".gitignore", "LICENSE.txt", "tools/build.py", "tests/run.py", "PLAN.md",
    "tests/stubs.lua", "tests/scenarios.lua", "tests/jobs.lua", "tests/requirements.txt",
)


def read(relative):
    file = ROOT / relative
    if file.is_symlink() or not file.resolve().is_relative_to(ROOT):
        raise ValueError(f"Refusing link outside source tree: {relative}")
    return file.read_bytes()


def archive(filename, folder, mapping):
    path = DIST / filename
    with ZipFile(path, "w") as out:
        for name, source in sorted(mapping.items()):
            info = ZipInfo(f"{folder}/{name}" if folder else name, (2000, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (0o100755 if name.endswith(".sh") else 0o100644) << 16
            out.writestr(info, read(source), compress_type=ZIP_DEFLATED, compresslevel=9)
    with ZipFile(path) as check:
        if check.testzip() or len(check.namelist()) != len(mapping):
            raise RuntimeError(f"Broken archive: {filename}")
    print(f"{filename}  ({len(mapping)} files)")
    return f"{sha256(path.read_bytes()).hexdigest()}  {filename}\n"


def main():
    version = re.search(rb'version\s*=\s*"([0-9a-z.-]+)"', read(f"{PLUGIN}/_meta.lua"))[1].decode()
    if read("LICENSE.txt") != read(f"{PLUGIN}/LICENSE.txt"):
        raise ValueError("Keep both license copies identical")
    if set(RUNTIME) != {p.name for p in (ROOT / PLUGIN).glob("*.lua")} | {"LICENSE.txt"}:
        raise ValueError("Review plugin modules and update RUNTIME")
    DIST.mkdir(exist_ok=True)
    runtime = {name: f"{PLUGIN}/{name}" for name in RUNTIME}
    docs = {name: name for name in DOCS}
    install = {f"koreader/plugins/{PLUGIN}/{name}": path for name, path in {**runtime, **docs}.items()}
    sources = {name: name for name in (*runtime.values(), *DOCS, *SOURCE)}
    checksums = archive(f"substack-app-v{version}.zip", "", install)
    checksums += archive(f"substack-app-v{version}-source.zip", "substack-kindle", sources)
    (DIST / "SHA256SUMS.txt").write_text(checksums, encoding="ascii")


if __name__ == "__main__":
    main()
