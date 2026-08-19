"""FusionFix offline test harness.

Builds throwaway profile layouts under the scratch directory, runs src/main.lua
inside a real Lua interpreter (lupa) with the shimloader environment simulated,
and asserts on the FusionFix.log it produces.

    python tests/run_tests.py
"""

import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from lupa import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]
MAIN_LUA = ROOT / "src" / "main.lua"

# A tiny, harmless, fast-exiting stand-in for Fusion.exe.
FAKE_FUSION_SOURCE = Path(os.environ.get("WINDIR", r"C:\Windows")) / "System32" / "where.exe"

FAILURES = []


def check(name, condition, detail=""):
    status = "PASS" if condition else "FAIL"
    print(f"  [{status}] {name}" + (f" -- {detail}" if detail and not condition else ""))
    if not condition:
        FAILURES.append(name)


class Profile:
    """A disposable r2modman-style shimloader profile plus a fake game folder."""

    def __init__(self, root: Path, package_name: str = "forder-FusionFix"):
        self.root = root
        self.package_name = package_name
        self.mod_dir = root / "profile" / "shimloader" / "mod"
        self.pak_dir = root / "profile" / "shimloader" / "pak"
        self.cfg_dir = root / "profile" / "shimloader" / "cfg"
        self.win64 = root / "game" / "VotV" / "Binaries" / "Win64"
        self.package_root = self.mod_dir / package_name
        self.fusion_root = self.mod_dir / "NynrahGhost-Fusion"

    def build(self, fusion_folder: str = "NynrahGhost-Fusion", with_fusion: bool = True):
        for path in (self.mod_dir, self.pak_dir, self.cfg_dir, self.win64):
            path.mkdir(parents=True, exist_ok=True)
        (self.package_root / "Scripts").mkdir(parents=True, exist_ok=True)
        shutil.copyfile(MAIN_LUA, self.package_root / "Scripts" / "main.lua")
        # Ship the sibling module the same way the package does, so the real
        # load path is exercised rather than a stub.
        shutil.copyfile(ROOT / "src" / "conflict_screen.lua",
                        self.package_root / "Scripts" / "conflict_screen.lua")
        (self.package_root / "enabled.txt").write_text("", encoding="ascii")
        (self.win64 / "VotV-Win64-Shipping.exe").write_bytes(b"stub")

        if with_fusion:
            self.fusion_root = self.mod_dir / fusion_folder
            self.fusion_root.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(FAKE_FUSION_SOURCE, self.fusion_root / "Fusion.exe")
        return self

    def add_pak(self, name: str, payload: bytes = b"pak"):
        target = self.pak_dir / name.replace("/", os.sep)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(payload)
        return target

    def seed_last_write(self):
        path = self.fusion_root / "LastWrite.bin"
        path.write_text("seeded\n", encoding="utf-8")
        return path

    def write_config(self, text: str):
        (self.cfg_dir / "FusionFix.cfg").write_text(text, encoding="utf-8")

    def write_fusion_log(self, text: str):
        (self.fusion_root / "log.txt").write_text(text, encoding="utf-8")

    @property
    def log_text(self) -> str:
        path = self.package_root / "FusionFix.log"
        if not path.is_file():
            return ""
        return path.read_text(encoding="utf-8", errors="replace")

    def clear_log(self):
        path = self.package_root / "FusionFix.log"
        if path.is_file():
            path.unlink()


def run_lua(profile: Profile, env: dict, cwd: Path):
    """Execute main.lua exactly where it would sit inside the profile."""
    previous_env = {}
    for key, value in env.items():
        previous_env[key] = os.environ.get(key)
        if value is None:
            os.environ.pop(key, None)
        else:
            os.environ[key] = value

    previous_cwd = os.getcwd()
    os.chdir(cwd)
    try:
        lua = LuaRuntime(unpack_returned_tuples=True)
        script = profile.package_root / "Scripts" / "main.lua"
        lua.execute(f'dofile([[{script}]])')
    finally:
        os.chdir(previous_cwd)
        for key, value in previous_env.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value


def base_env(profile: Profile):
    return {
        "SHIMLOADER_MOD_DIR": str(profile.mod_dir),
        "SHIMLOADER_PAK_DIR": str(profile.pak_dir),
        "SHIMLOADER_CFG_DIR": str(profile.cfg_dir),
        "SHIMLOADER_OVERLAY_DIR": None,
    }


def test_thunderstore_package_name(work: Path):
    print("\ntest: package folder name is discovered, not guessed")
    # The 0.1.0 launcher only recognised three hard-coded folder names. Any
    # namespace other than those made it give up, which is what shipped.
    for package_name in ("forder-FusionFix", "SomeoneElse-FusionFix", "FusionFix"):
        profile = Profile(work / package_name.replace("-", "_"), package_name).build()
        profile.add_pak("Firetower/Firetower_P.pak")
        run_lua(profile, base_env(profile), profile.win64)
        text = profile.log_text
        check(
            f"{package_name}: found its own package root",
            str(profile.package_root) in text,
            text,
        )
        check(
            f"{package_name}: found Fusion",
            "fusion root  :" in text and str(profile.fusion_root) in text,
            text,
        )


def test_rebuild_forced_when_mod_added(work: Path):
    print("\ntest: adding a mod invalidates Fusion's staleness cache")
    profile = Profile(work / "rebuild").build()
    profile.add_pak("Firetower/Firetower_P.pak")
    last_write = profile.seed_last_write()

    run_lua(profile, base_env(profile), profile.win64)
    check("first run forces a rebuild", "First run for this profile" in profile.log_text)
    check("first run removed LastWrite.bin", not last_write.exists())

    # Second launch, nothing changed: Fusion's own decision must be left alone.
    last_write = profile.seed_last_write()
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("unchanged set is left alone", "Mod/pak set unchanged" in profile.log_text)
    check("unchanged set keeps LastWrite.bin", last_write.exists())

    # Now install a new prop mod, exactly the AKM situation.
    profile.add_pak("AKM/AKM_P.pak")
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("new pak forces a rebuild", "Mod/pak set changed" in profile.log_text)
    check("new pak removed LastWrite.bin", not last_write.exists())

    # And an in-place content update of an existing pak.
    last_write = profile.seed_last_write()
    profile.add_pak("AKM/AKM_P.pak", payload=b"pak-updated-larger")
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("updated pak forces a rebuild", "Mod/pak set changed" in profile.log_text)
    check("updated pak removed LastWrite.bin", not last_write.exists())


def test_fusion_output_is_not_an_input(work: Path):
    print("\ntest: Fusion's own patch pak never triggers a rebuild")
    profile = Profile(work / "nofeedback").build()
    profile.add_pak("Firetower/Firetower_P.pak")
    profile.seed_last_write()
    run_lua(profile, base_env(profile), profile.win64)  # first run, settles state

    # Fusion writes its merged patch into the pak directory and restarts the
    # game. If that file counted as an input, every launch would rebuild and
    # restart forever.
    profile.add_pak("NynrahGhost-Fusion/FusionPatch_P.pak", payload=b"merged tables")
    last_write = profile.seed_last_write()
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("patch pak ignored", "Mod/pak set unchanged" in profile.log_text, profile.log_text)
    check("no rebuild loop", last_write.exists())

    # A rebuilt patch of a different size must also be ignored.
    profile.add_pak("NynrahGhost-Fusion/FusionPatch_P.pak", payload=b"merged tables, second build")
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("rebuilt patch still ignored", "Mod/pak set unchanged" in profile.log_text, profile.log_text)


def test_log_fallback_without_environment(work: Path):
    print("\ntest: shimloader-log.txt fallback when the environment is empty")
    profile = Profile(work / "logfallback").build()
    profile.add_pak("Firetower/Firetower_P.pak")
    (profile.win64 / "shimloader-log.txt").write_text(
        "INFO shimloader: starting\n"
        'INFO args: ["--mod-dir", "{mod}", "--pak-dir", "{pak}", "--cfg-dir", "{cfg}"]\n'.format(
            mod=str(profile.mod_dir), pak=str(profile.pak_dir), cfg=str(profile.cfg_dir)
        ),
        encoding="utf-8",
    )
    env = {key: None for key in base_env(profile)}
    run_lua(profile, env, profile.win64)
    text = profile.log_text
    check("mod dir came from the log", "(shimloader-log.txt)" in text, text)
    check("fusion still located", str(profile.fusion_root) in text, text)


def test_command_line_form_log(work: Path):
    print("\ntest: plain command-line form in shimloader-log.txt")
    profile = Profile(work / "cmdline").build()
    profile.add_pak("Firetower/Firetower_P.pak")
    (profile.win64 / "shimloader-log.txt").write_text(
        'shimloader --mod-dir "{mod}" --pak-dir "{pak}" --cfg-dir "{cfg}"\n'.format(
            mod=str(profile.mod_dir), pak=str(profile.pak_dir), cfg=str(profile.cfg_dir)
        ),
        encoding="utf-8",
    )
    env = {key: None for key in base_env(profile)}
    run_lua(profile, env, profile.win64)
    check("mod dir parsed from command line", "(shimloader-log.txt)" in profile.log_text)


def test_renamed_fusion_folder(work: Path):
    print("\ntest: Fusion installed under a non-default folder name")
    profile = Profile(work / "renamed").build(fusion_folder="Fusion")
    profile.add_pak("Firetower/Firetower_P.pak")
    run_lua(profile, base_env(profile), profile.win64)
    text = profile.log_text
    check("found Fusion by scan", "(scan)" in text and str(profile.fusion_root) in text, text)


def test_missing_fusion(work: Path):
    print("\ntest: Fusion not installed at all")
    profile = Profile(work / "nofusion").build(with_fusion=False)
    profile.add_pak("Firetower/Firetower_P.pak")
    run_lua(profile, base_env(profile), profile.win64)
    text = profile.log_text
    check("clear message, no crash", "Fusion.exe was not found" in text, text)
    # Bailing here used to be the entire log, leaving nothing to diagnose from
    # and no explanation of why the datatable check never ran.
    check("says why the datatable check cannot run", "repak.exe that ships inside" in text, text)
    check("report still written", (profile.package_root / "FusionFix-report.txt").is_file())


def test_preview_notice(work: Path):
    print("\ntest: preview_notice draws the page with nothing wrong")
    if not REPAK.is_file() or not SAMPLE_OVERRIDE_PAK.is_file():
        check("repak and a sample pak available", False, "not present on this machine")
        return
    # One claimant only: nothing to disable, so the page would never appear on
    # its own. The preview switch exists to check the page itself.
    profile, mod_pak = conflict_profile(work / "preview", with_fusion_patch=False)
    profile.write_config("preview_notice = 1\n")
    run_lua(profile, base_env(profile), profile.win64)
    text = profile.log_text
    check("no conflict found", "No pak contests a base datatable" in text, text)
    check("says what the lone claimant claims",
          "claims list_craftRecipes, list_props - nothing else does" in text, text)
    check("preview attempted", "drawing the page with placeholder names" in text, text)
    check("mod untouched", mod_pak.is_file())


def test_empty_mod_dir(work: Path):
    print("\ntest: a resolved but empty mod directory is diagnosed")
    profile = Profile(work / "emptymods").build(with_fusion=False)
    # Our own package is the only thing in there; drop it so the directory is
    # genuinely empty, the way a wrong --mod-dir on Linux looks.
    env = base_env(profile)
    env["SHIMLOADER_MOD_DIR"] = str(profile.root / "profile" / "shimloader" / "does-not-exist")
    run_lua(profile, env, profile.win64)
    text = profile.log_text
    check("empty mod dir diagnosed", "contains no mods" in text, text)
    check("linux hint given", "dwmapi=n,b" in text, text)


def build_slow_fusion(work: Path):
    """Compile the stand-in Fusion.exe that runs for five seconds."""
    csc = Path(os.environ.get("WINDIR", r"C:\Windows")) / "Microsoft.NET" / "Framework64" / "v4.0.30319" / "csc.exe"
    if not csc.is_file():
        return None
    out = work / "SlowFusion.exe"
    result = subprocess.run(
        [str(csc), "/nologo", "/target:exe", "/platform:anycpu", f"/out:{out}",
         str(Path(__file__).with_name("SlowFusion.cs"))],
        capture_output=True, text=True)
    return out if result.returncode == 0 and out.is_file() else None


def test_launch_does_not_block(work: Path):
    print("\ntest: starting Fusion does not block the game thread")
    slow = build_slow_fusion(work)
    if slow is None:
        check("stand-in Fusion compiled", False, "csc.exe unavailable")
        return

    profile = Profile(work / "nonblocking").build()
    profile.add_pak("AKM/AKM_P.pak")
    shutil.copyfile(slow, profile.fusion_root / "Fusion.exe")

    started = time.monotonic()
    run_lua(profile, base_env(profile), profile.win64)
    elapsed = time.monotonic() - started

    # 0.2.0 read the popen pipe, which the detached child inherits, so this
    # took as long as Fusion itself: the game froze and the trailing log lines
    # were lost when Fusion restarted it.
    check(f"returned promptly ({elapsed:.1f}s, Fusion runs 5s)", elapsed < 3.0)
    check("log reaches the end", "Wrote " in profile.log_text, profile.log_text)
    check("report written", (profile.package_root / "FusionFix-report.txt").is_file())

    # Returning early is only correct if Fusion is genuinely running detached,
    # so wait for its own start marker rather than assuming.
    started_marker = profile.fusion_root / "SlowFusion.started"
    deadline = time.monotonic() + 5.0
    while not started_marker.is_file() and time.monotonic() < deadline:
        time.sleep(0.1)
    check("Fusion actually started, detached", started_marker.is_file())
    if not started_marker.is_file():
        return

    # The four directory arguments must arrive in the order Fusion expects.
    marker = started_marker.read_text(encoding="utf-8")
    passed = marker.splitlines()[1:]
    check("four arguments passed", len(passed) == 4, marker)
    check("argument order win64/mod/pak/cfg",
          passed == [str(profile.win64), str(profile.mod_dir),
                     str(profile.pak_dir), str(profile.cfg_dir)], marker)


def test_auto_skips_when_fusion_self_starts(work: Path):
    print("\ntest: no competing launch when Fusion already started itself")
    profile = Profile(work / "selfstart").build()
    profile.add_pak("AKM/AKM_P.pak")
    # Fusion's own UE4SS launcher runs first and logs the profile pak paths,
    # exactly as in the report from the field.
    profile.write_fusion_log(
        "[INFO] Initializing\n"
        f"[DEBUG] File: {profile.pak_dir}\\AKM\\AKM_P.pak\n"
        "[DEBUG] Is equal: False\n"
    )
    last_write = profile.seed_last_write()
    run_lua(profile, base_env(profile), profile.win64)
    text = profile.log_text
    check("detected Fusion's own launcher", "starts itself correctly here" in text, text)
    check("did not start a second copy", "Fusion started with the physical" not in text, text)
    check("left the cache alone", last_write.exists())

    # launch = always overrides it for anyone who needs the old behaviour.
    profile.write_config("launch = always\n")
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("launch = always still launches",
          "Fusion started with the physical" in profile.log_text, profile.log_text)


REPAK = Path("G:/VotV/_tools/repak/bin/repak.exe")
SAMPLE_OVERRIDE_PAK = Path(
    r"G:\VotV\WindowsNoEditor\VotV\Content\Paks\LogicMods\AAKO_P.pak")


def conflict_profile(root: Path, with_fusion_patch: bool):
    """A profile holding a mod that ships its own copy of the base list_props."""
    profile = Profile(root).build()
    shutil.copyfile(REPAK, profile.fusion_root / "repak.exe")
    mod_pak = profile.pak_dir / "Unknown-AAKO" / "AAKO_P.pak"
    mod_pak.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(SAMPLE_OVERRIDE_PAK, mod_pak)
    if with_fusion_patch:
        # Fusion's merged output claims the same asset path. The sample pak
        # provides list_props too, which is exactly the situation being tested.
        patch = profile.pak_dir / "NynrahGhost-Fusion" / "FusionPatch_P.pak"
        patch.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(SAMPLE_OVERRIDE_PAK, patch)
    return profile, mod_pak


def test_lone_override_is_not_a_conflict(work: Path):
    print("\ntest: a single override with nothing to fight is left alone")
    if not REPAK.is_file() or not SAMPLE_OVERRIDE_PAK.is_file():
        check("repak and a sample pak available", False, "not present on this machine")
        return
    profile, mod_pak = conflict_profile(work / "lone", with_fusion_patch=False)
    run_lua(profile, base_env(profile), profile.win64)
    text = profile.log_text
    check("no conflict claimed", "No pak contests a base datatable" in text, text)
    check("mod left enabled", mod_pak.is_file())


def test_contested_pak_is_turned_off(work: Path):
    print("\ntest: a pak contesting Fusion's table is turned off and announced")
    if not REPAK.is_file() or not SAMPLE_OVERRIDE_PAK.is_file():
        check("repak and a sample pak available", False, "not present on this machine")
        return
    profile, mod_pak = conflict_profile(work / "contested", with_fusion_patch=True)
    run_lua(profile, base_env(profile), profile.win64)
    text = profile.log_text

    check("conflict reported", "claim a base datatable that Fusion also writes" in text, text)
    check("mod named", "Unknown-AAKO" in text, text)
    check("table named", "list_props" in text, text)
    check("fix direction given", "_Content/main/datatables/_list_props" in text, text)
    check("turned off", "Turned off Unknown-AAKO" in text, text)

    # Renamed, never deleted.
    parked = mod_pak.with_name(mod_pak.name + ".fusionfix-disabled")
    check("pak renamed out of the way", parked.is_file() and not mod_pak.is_file())
    check("nothing deleted", parked.stat().st_size == SAMPLE_OVERRIDE_PAK.stat().st_size)

    state = profile.package_root / "FusionFix-disabled.txt"
    check("state file lists the mod",
          state.is_file() and "Unknown-AAKO" in state.read_text(encoding="utf-8"))
    check("notice attempted",
          "conflict notice" in text, text)

    # Second launch must be stable: still contested, still parked, no flapping.
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("stays turned off", parked.is_file() and not mod_pak.is_file())
    check("no re-enable flap", "Re-enabled" not in profile.log_text, profile.log_text)


def test_restore_when_conflict_goes_away(work: Path):
    print("\ntest: the pak comes back once nothing contests it")
    if not REPAK.is_file() or not SAMPLE_OVERRIDE_PAK.is_file():
        check("repak and a sample pak available", False, "not present on this machine")
        return
    profile, mod_pak = conflict_profile(work / "restore", with_fusion_patch=True)
    run_lua(profile, base_env(profile), profile.win64)
    parked = mod_pak.with_name(mod_pak.name + ".fusionfix-disabled")
    check("parked first", parked.is_file())

    # The other claimant leaves - Fusion uninstalled, or its patch cleared.
    (profile.pak_dir / "NynrahGhost-Fusion" / "FusionPatch_P.pak").unlink()
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("restored", mod_pak.is_file() and not parked.is_file())
    check("restore logged", "Re-enabled" in profile.log_text, profile.log_text)


def test_notify_only_changes_nothing(work: Path):
    print("\ntest: conflict_action = notify reports without touching anything")
    if not REPAK.is_file() or not SAMPLE_OVERRIDE_PAK.is_file():
        check("repak and a sample pak available", False, "not present on this machine")
        return
    profile, mod_pak = conflict_profile(work / "notifyonly", with_fusion_patch=True)
    profile.write_config("conflict_action = notify\n")
    run_lua(profile, base_env(profile), profile.win64)
    text = profile.log_text
    check("still reported", "claim a base datatable that Fusion also writes" in text, text)
    check("nothing renamed", mod_pak.is_file())
    check("said so", "nothing was changed" in text, text)

    profile.write_config("conflict_action = ignore\n")
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("ignore skips the scan", "not inspected" in profile.log_text, profile.log_text)


def test_conflict_screen_logic(work: Path):
    print("\ntest: the on-screen notice, against a fake UE4SS surface")
    harness = Path(__file__).with_name("conflict_screen_harness.lua")
    module = ROOT / "src" / "conflict_screen.lua"
    lua = LuaRuntime(unpack_returned_tuples=True)
    chunk = lua.eval(f"loadfile([[{harness}]])")
    if chunk is None:
        check("harness loads", False, "loadfile returned nil")
        return
    results = chunk(str(module))
    if results is None:
        check("harness returns results", False, "nil")
        return
    for index in range(1, len(results) + 1):
        row = results[index]
        check(row["name"], row["ok"], row["detail"])


def test_config_disable(work: Path):
    print("\ntest: FusionFix.cfg can disable the mod")
    profile = Profile(work / "disabled").build()
    profile.write_config("# user config\nenabled = 0\n")
    run_lua(profile, base_env(profile), profile.win64)
    check("respects enabled=0", "Disabled by FusionFix.cfg" in profile.log_text)


def test_config_fusion_dir(work: Path):
    print("\ntest: FusionFix.cfg fusion_dir override")
    profile = Profile(work / "override").build(fusion_folder="Weird-Name")
    profile.add_pak("Firetower/Firetower_P.pak")
    profile.write_config(f"fusion_dir = {profile.fusion_root}\n")
    run_lua(profile, base_env(profile), profile.win64)
    check("uses the configured folder", "(config)" in profile.log_text, profile.log_text)


def test_fusion_error_report(work: Path):
    print("\ntest: the previous Fusion run's failures are named")
    profile = Profile(work / "report").build()
    profile.add_pak("AKM/AKM_P.pak")
    profile.write_fusion_log(
        "Fusion start\n"
        "Reading pak Firetower_P.pak\n"
        "Merged 3 rows\n"
        "Reading pak AKM_P.pak\n"
        "[ERROR] System.ArgumentOutOfRangeException: Index was out of range. "
        "(Parameter 'index') at Fusion.FuseDatatables\n"
        "Fusion end\n"
    )
    run_lua(profile, base_env(profile), profile.win64)
    text = profile.log_text
    check("error surfaced", "Fusion reported 1 problem(s)" in text, text)
    check("offending pak named", "AKM_P.pak" in text, text)

    # The same log must not be reported twice.
    profile.clear_log()
    run_lua(profile, base_env(profile), profile.win64)
    check("not reported again", "Fusion reported" not in profile.log_text, profile.log_text)


def test_overlay_warning(work: Path):
    print("\ntest: --overlay-dir profiles get a warning")
    profile = Profile(work / "overlay").build()
    profile.add_pak("Firetower/Firetower_P.pak")
    env = base_env(profile)
    env["SHIMLOADER_OVERLAY_DIR"] = str(profile.root / "profile" / "shimloader" / "overlay")
    run_lua(profile, env, profile.win64)
    check("overlay warning present", "drops --overlay-dir" in profile.log_text)


def test_direct_ue4ss_install(work: Path):
    print("\ntest: direct Win64/Mods install with no shimloader at all")
    root = work / "direct"
    win64 = root / "WindowsNoEditor" / "VotV" / "Binaries" / "Win64"
    mods = win64 / "Mods"
    package_root = mods / "FusionFix"
    (package_root / "Scripts").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(MAIN_LUA, package_root / "Scripts" / "main.lua")
    fusion_root = mods / "NynrahGhost-Fusion"
    fusion_root.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(FAKE_FUSION_SOURCE, fusion_root / "Fusion.exe")
    logic_mods = root / "WindowsNoEditor" / "VotV" / "Content" / "Paks" / "LogicMods"
    logic_mods.mkdir(parents=True, exist_ok=True)
    (logic_mods / "AKM_P.pak").write_bytes(b"pak")
    (win64 / "VotV-Win64-Shipping.exe").write_bytes(b"stub")

    profile = Profile(root, "FusionFix")
    profile.mod_dir = mods
    profile.package_root = package_root
    profile.fusion_root = fusion_root
    profile.win64 = win64

    env = {
        "SHIMLOADER_MOD_DIR": None,
        "SHIMLOADER_PAK_DIR": None,
        "SHIMLOADER_CFG_DIR": None,
        "SHIMLOADER_OVERLAY_DIR": None,
    }
    run_lua(profile, env, win64)
    text = profile.log_text
    check("mod dir derived from script path", "(own script path)" in text, text)
    check("pak dir derived", str(logic_mods) in text, text)
    check("fusion located", str(fusion_root) in text, text)


def main():
    if not FAKE_FUSION_SOURCE.is_file():
        print(f"missing stand-in executable: {FAKE_FUSION_SOURCE}")
        return 2

    work = Path(tempfile.mkdtemp(prefix="fusionfix-tests-"))
    print(f"workspace: {work}")
    try:
        test_thunderstore_package_name(work)
        test_rebuild_forced_when_mod_added(work)
        test_fusion_output_is_not_an_input(work)
        test_log_fallback_without_environment(work)
        test_command_line_form_log(work)
        test_renamed_fusion_folder(work)
        test_missing_fusion(work)
        test_launch_does_not_block(work)
        test_auto_skips_when_fusion_self_starts(work)
        test_lone_override_is_not_a_conflict(work)
        test_contested_pak_is_turned_off(work)
        test_restore_when_conflict_goes_away(work)
        test_notify_only_changes_nothing(work)
        test_preview_notice(work)
        test_conflict_screen_logic(work)
        test_empty_mod_dir(work)
        test_config_disable(work)
        test_config_fusion_dir(work)
        test_fusion_error_report(work)
        test_overlay_warning(work)
        test_direct_ue4ss_install(work)
    finally:
        shutil.rmtree(work, ignore_errors=True)

    print()
    if FAILURES:
        print(f"{len(FAILURES)} failure(s): " + ", ".join(FAILURES))
        return 1
    print("all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
