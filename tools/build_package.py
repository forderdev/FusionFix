"""Build the FusionFix Thunderstore and GitHub-source archives.

No compiler is needed: the mod is a single Lua script.

    python tools/build_package.py

The Thunderstore archive is validated against the site's packaging rules and
against r2modman's shimloader install rules before it is written, so a failed
"Import local mod" is caught here rather than on someone else's machine.
"""

import hashlib
import json
import re
import shutil
import struct
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
STAGE = DIST / "stage"

# Copied into the Thunderstore archive root. README.md becomes the package page.
# Shipped to players. INSTALL.md is written for whoever publishes the mod and
# stays in the source archive only.
DOCS = ("README.md", "CHANGELOG.md", "MODERATOR_NOTES.md", "LINUX.md", "LICENSE")

# Extra files that only go into the source archive.
SOURCE_EXTRA = (
    "INSTALL.md",
    "src/main.lua",
    "src/conflict_screen.lua",
    "tools/build_package.py",
    "tools/Diagnose-FusionFix.ps1",
    "tools/diagnose-fusionfix.sh",
    "tests/run_tests.py",
    "tests/prove_0_1_0_regression.py",
    "tests/conflict_screen_harness.lua",
    "tests/SlowFusion.cs",
    "docs/FusionFix.cfg.example",
    "docs/ROOT-CAUSE.md",
    ".gitignore",
)

# Top-level directories r2modman recognises for a shimloader game. Anything else
# would be dumped into the default route and silently do nothing.
SHIMLOADER_ROUTES = ("mod", "pak", "cfg", "overlay")

THUNDERSTORE_NAME = re.compile(r"^[a-zA-Z0-9_]+$")
THUNDERSTORE_VERSION = re.compile(r"^\d+\.\d+\.\d+$")
THUNDERSTORE_DEPENDENCY = re.compile(r"^[a-zA-Z0-9_]+-[a-zA-Z0-9_]+-\d+\.\d+\.\d+$")


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def png_size(path: Path):
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise SystemExit(f"{path} is not a PNG")
    return struct.unpack(">II", data[16:24])


def validate_manifest(manifest: dict):
    problems = []

    name = manifest.get("name", "")
    if not THUNDERSTORE_NAME.match(name):
        problems.append(f"name {name!r} must match [a-zA-Z0-9_]+ (no dashes, no spaces)")

    version = manifest.get("version_number", "")
    if not THUNDERSTORE_VERSION.match(version):
        problems.append(f"version_number {version!r} must be MAJOR.MINOR.PATCH")

    description = manifest.get("description", "")
    if not description:
        problems.append("description is empty")
    elif len(description) > 250:
        problems.append(f"description is {len(description)} characters, the limit is 250")

    website = manifest.get("website_url", "")
    if website and not website.startswith(("http://", "https://")):
        problems.append(f"website_url {website!r} must be a full URL or an empty string")

    dependencies = manifest.get("dependencies")
    if not isinstance(dependencies, list):
        problems.append("dependencies must be a list")
    else:
        for dependency in dependencies:
            if not THUNDERSTORE_DEPENDENCY.match(dependency):
                problems.append(f"dependency {dependency!r} must be Namespace-Name-X.Y.Z")

    if problems:
        raise SystemExit("manifest.json is not publishable:\n  - " + "\n  - ".join(problems))


def stage_thunderstore() -> Path:
    if STAGE.exists():
        shutil.rmtree(STAGE)
    (STAGE / "mod" / "Scripts").mkdir(parents=True)

    for name in DOCS:
        source = ROOT / name
        if source.is_file():
            shutil.copy2(source, STAGE / name)
    shutil.copy2(ROOT / "manifest.json", STAGE / "manifest.json")
    shutil.copy2(ROOT / "icon.png", STAGE / "icon.png")
    for name in ("main.lua", "conflict_screen.lua"):
        shutil.copy2(ROOT / "src" / name, STAGE / "mod" / "Scripts" / name)

    # UE4SS starts a Lua mod only when this marker is present next to Scripts/.
    (STAGE / "mod" / "enabled.txt").write_text("", encoding="ascii")

    checksums = []
    for path in sorted(STAGE.rglob("*")):
        if path.is_file():
            checksums.append(f"{sha256(path)}  {path.relative_to(STAGE).as_posix()}")
    (STAGE / "PACKAGE-CHECKSUMS.txt").write_text(
        "\n".join(checksums) + "\n", encoding="ascii", newline="\n")
    return STAGE


def zip_tree(source: Path, target: Path) -> Path:
    target.unlink(missing_ok=True)
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted(source.rglob("*")):
            if path.is_file():
                archive.write(path, path.relative_to(source).as_posix())
    return target


def validate_archive(package: Path, manifest: dict):
    problems = []
    with zipfile.ZipFile(package) as archive:
        if archive.testzip() is not None:
            raise SystemExit(f"ZIP integrity test failed: {package}")
        names = archive.namelist()
        lookup = set(names)

        # Thunderstore reads these from the archive root, never from a wrapper
        # directory. A zip of the folder instead of its contents fails here.
        for required in ("manifest.json", "icon.png", "README.md"):
            if required not in lookup:
                problems.append(f"{required} is missing from the archive root")

        if "mod/Scripts/main.lua" not in lookup:
            problems.append("mod/Scripts/main.lua is missing; the mod would install empty")
        if "mod/Scripts/conflict_screen.lua" not in lookup:
            problems.append("mod/Scripts/conflict_screen.lua is missing; main.lua loads it "
                            "by name and the on-screen notice would never appear")
        if "mod/enabled.txt" not in lookup:
            problems.append("mod/enabled.txt is missing; UE4SS would not start the mod")

        for name in names:
            top = name.split("/")[0]
            if "/" in name and top not in SHIMLOADER_ROUTES:
                problems.append(f"{name}: top-level directory {top!r} is not a shimloader route")
            if name.lower().endswith((".exe", ".dll")):
                problems.append(f"{name}: FusionFix must not ship binaries")
            if "Fusion.exe" in name:
                problems.append(f"{name}: the original Fusion executable must not be redistributed")

        embedded = json.loads(archive.read("manifest.json").decode("utf-8"))
        if embedded != manifest:
            problems.append("the manifest inside the archive differs from manifest.json")

        script = archive.read("mod/Scripts/main.lua").decode("utf-8")
        if manifest["version_number"] not in script:
            problems.append("main.lua does not report the manifest version")

    width, height = png_size(package.parent.parent / "icon.png")
    if (width, height) != (256, 256):
        problems.append(f"icon.png is {width}x{height}, Thunderstore requires exactly 256x256")

    size = package.stat().st_size
    if size > 500 * 1024 * 1024:
        problems.append(f"archive is {size} bytes, the limit is 500 MB")

    if problems:
        raise SystemExit("package is not publishable:\n  - " + "\n  - ".join(problems))


def build_source_archive(manifest: dict) -> Path:
    target = DIST / f"FusionFix-{manifest['version_number']}-GitHub-Source.zip"
    target.unlink(missing_ok=True)
    missing = []
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name in ("manifest.json", "icon.png") + DOCS + SOURCE_EXTRA:
            path = ROOT / name
            if path.is_file():
                archive.write(path, name)
            elif name != "LICENSE":
                missing.append(name)
    if missing:
        raise SystemExit("source archive is incomplete: " + ", ".join(missing))
    return target


def main():
    manifest = json.loads((ROOT / "manifest.json").read_text(encoding="utf-8"))
    validate_manifest(manifest)

    DIST.mkdir(exist_ok=True)
    stage = stage_thunderstore()
    package = zip_tree(stage, DIST / f"FusionFix-{manifest['version_number']}-Thunderstore-r2modman.zip")
    validate_archive(package, manifest)
    source = build_source_archive(manifest)

    print(f"manifest : {manifest['name']} {manifest['version_number']}")
    print(f"depends  : {', '.join(manifest['dependencies'])}")
    print()
    for path in (package, source):
        print(f"{sha256(path)}  {path.name}  ({path.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
