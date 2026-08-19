"""Reproduce the shipped FusionFix 0.1.0 failure in the same harness.

0.1.0 looked for its own launcher under three hard-coded folder names while the
published Thunderstore package is called `FusionFix`, so r2modman installs it as
`<namespace>-FusionFix` and none of the three ever match. The script then
returns before Fusion is started.

    python tests/prove_0_1_0_regression.py <path-to-0.1.0-main.lua>
"""

import os
import shutil
import sys
import tempfile
from pathlib import Path

from lupa import LuaRuntime

CAPTURE = r"""
_G.__lines = {}
local original = print
print = function(...)
    local parts = {}
    for index = 1, select("#", ...) do
        parts[index] = tostring((select(index, ...)))
    end
    _G.__lines[#_G.__lines + 1] = table.concat(parts, "\t")
end
"""


def run(script: Path, cwd: Path, env: dict):
    saved = {k: os.environ.get(k) for k in env}
    for key, value in env.items():
        if value is None:
            os.environ.pop(key, None)
        else:
            os.environ[key] = value
    previous = os.getcwd()
    os.chdir(cwd)
    try:
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute(CAPTURE)
        lua.execute(f"dofile([[{script}]])")
        return list(lua.globals().__lines.values())
    finally:
        os.chdir(previous)
        for key, value in saved.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    old_main = Path(sys.argv[1]).resolve()
    if not old_main.is_file():
        print(f"not found: {old_main}")
        return 2

    work = Path(tempfile.mkdtemp(prefix="fusionfix-0.1.0-"))
    try:
        # Exactly what r2modman produces for the published package.
        mod_dir = work / "profile" / "shimloader" / "mod"
        pak_dir = work / "profile" / "shimloader" / "pak"
        cfg_dir = work / "profile" / "shimloader" / "cfg"
        win64 = work / "game" / "VotV" / "Binaries" / "Win64"
        package_root = mod_dir / "forder-FusionFix"
        fusion_root = mod_dir / "NynrahGhost-Fusion"
        for path in (pak_dir, cfg_dir, win64, package_root / "Scripts",
                     package_root / "tools", fusion_root):
            path.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(old_main, package_root / "Scripts" / "main.lua")
        (package_root / "tools" / "FusionShimloaderLauncher.exe").write_bytes(b"stub")
        (fusion_root / "Fusion.exe").write_bytes(b"stub")
        (win64 / "VotV-Win64-Shipping.exe").write_bytes(b"stub")

        lines = run(
            package_root / "Scripts" / "main.lua",
            win64,
            {
                "SHIMLOADER_MOD_DIR": str(mod_dir),
                "SHIMLOADER_PAK_DIR": str(pak_dir),
                "SHIMLOADER_CFG_DIR": str(cfg_dir),
            },
        )
        print("--- FusionFix 0.1.0 output in a stock r2modman profile ---")
        for line in lines:
            print(line)
        print("----------------------------------------------------------")

        bailed = any("was not found in the physical profile" in line for line in lines)
        print()
        print("launcher located :", "NO" if bailed else "yes")
        print("Fusion started   :", "NO" if bailed else "yes")
        return 0 if bailed else 1
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
