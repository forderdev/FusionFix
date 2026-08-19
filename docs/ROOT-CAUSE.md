# Why props showed up as `error`, and why FusionFix 0.1.0 did not help

Written against the shipped artefacts:

- `FusionFix-0.1.0-Thunderstore-r2modman.zip`
  (`sha256 7f8118c55dda57c55b7446130cf3fd1fe3060931854d1018242a99dd90587785`)
- `FusionFix-0.1.0-GitHub-Source.zip`
- `unreal-shimloader 1.1.7`
- `NynrahGhost-Fusion-0.8108.3` (behaviour reconstructed from its inputs,
  outputs and log; the executable is not redistributed and was not decompiled)

## How the pieces actually fit together

```
r2modman profile
  shimloader/mod/<Namespace>-<Mod>/…      -> virtualised onto Win64\Mods
  shimloader/pak/<Namespace>-<Mod>/*.pak  -> virtualised onto Content\Paks\LogicMods
  shimloader/cfg/*                        -> virtualised onto VotV\Config

shimloader publishes the real paths as SHIMLOADER_MOD_DIR / _PAK_DIR / _CFG_DIR
before ue4ss.dll loads, and its proxy DLL is dwmapi.dll.

Fusion.exe <win64> <mod-dir> <pak-dir> <cfg-dir>
  reads every pak under <pak-dir>
  merges each mod's list_props / list_store rows into the base tables
  writes  <pak-dir>\NynrahGhost-Fusion\FusionPatch_P.pak
  records <mod-dir>\NynrahGhost-Fusion\LastWrite.bin
  restarts VotV when the patch changed
```

A prop spawns as `error` when its row is missing from the merged
`list_props`. So every failure below has the same visible symptom.

## Cause 1 — FusionFix 0.1.0 never ran (fatal, affects everyone)

`mod/Scripts/main.lua` looked for its own helper under three hard-coded folder
names:

```lua
local packageCandidates = {
    modDir .. "\\forder-Fusion_090_Launcher_Fix",
    modDir .. "\\Unknown-Fusion_090_Launcher_Fix",
    modDir .. "\\Fusion_090_Launcher_Fix"
}
```

The published package is named `FusionFix` (`manifest.json` inside the shipped
zip). r2modman installs shimloader mods with `trackingMethod: "subdir"`, so the
folder on disk is `<Namespace>-FusionFix`. None of the three candidates can ever
match. The script prints

```
[Fusion 0.9 Fix] Launcher executable was not found in the physical profile.
```

and returns. Fusion is never started, no patch pak is ever built, and **every**
modded prop is `error`.

Reproduced offline in a stock profile layout:

```
python tests/prove_0_1_0_regression.py <0.1.0 main.lua>
```

The three names come from the package's earlier working title
(`fusion-fix/manifest.json` still says `Fusion_090_Launcher_Fix`); the manifest
was renamed for release and the Lua was not.

## Cause 2 — the helper could not run on Linux anyway

`mod/tools/FusionShimloaderLauncher.exe` is compiled by
`build-managed-tool.ps1` with
`%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe`, i.e. it targets .NET
Framework 4.x. A default Proton prefix has no .NET Framework. Even with cause 1
fixed, `io.popen` on the helper fails on every Linux and Steam Deck install.

## Cause 3 — Fusion's rebuild cache is never invalidated (the `error` prop after adding a mod)

Fusion records what it already merged in `LastWrite.bin`, one line per input
file. This is confirmed by the seeding code in the SmartTV-Live validation
script, which writes the input pak's and the patch pak's timestamps into that
file with the comment:

> Fusion scans its own output PAK on a normal game launch. Seed both active
> input timestamps so the first launch does not rebuild and restart the game.

A pak installed **after** that file was written has no entry in it. Fusion
compares what it recorded, finds nothing changed, skips the rebuild, and the new
mod's rows never reach `FusionPatch_P.pak`. Relaunching changes nothing, because
relaunching does not change `LastWrite.bin`. This is exactly the reported
behaviour — Firetower merged when it was installed, AKM was added later and
stayed `error` across restarts and new saves — and exactly why the manual
workaround circulating in the community is "delete the file in the Fusion folder
and it will rebuild".

Nothing in FusionFix 0.1.0 touched that file.

## Cause 4 — Fusion's own launcher mangles the paths

Fusion's bundled Lua launcher predates the current `shimloader-log.txt` format
and can resolve `--mod-dir`, `--pak-dir` and `--cfg-dir` to `","`. With no
usable directories it produces no patch at all. Worse, when Fusion restarts VotV
it rebuilds the command line from those same values, so a bad parse propagates
into the restarted process — which is what "no mods are loaded" after a Fusion
restart looks like from the player's side.

Working around this was 0.1.0's stated purpose, and it is still the right thing
to do; it just never got the chance to do it because of cause 1.

## Cause 5 — `--overlay-dir` is dropped on Fusion's restart

Fusion restarts VotV with mod, pak and cfg directories only. Anything routed
through `shimloader/overlay` disappears for that session.

## Cause 6 — `FuseDatatables` row-shape mismatch (inside Fusion, not fixable from outside)

Fusion 0.8108.3 throws `ArgumentOutOfRangeException` in `FuseDatatables` when a
mod row carries a different number of properties than the base row it is merged
into — typically a pak built against an older VotV. The rest of the merge
continues, so one mod's props stay `error` while everything else works. That is
a Fusion/mod-author problem; the correct response is to name the offending pak
instead of leaving the player guessing.

## Smaller defects in 0.1.0

| Where | Problem |
| --- | --- |
| `LaunchFusionFromEnvironment` | `Process.GetProcessesByName("Fusion")` cancels the launch for *any* process named `Fusion`, including Blackmagic Fusion and a hung Fusion from a previous run. |
| `LaunchFusionFromEnvironment` | 10-second stamp debounce also suppresses a legitimate relaunch after an early crash. |
| `NormalizePath` (C#) and `normalize` (Lua) | Collapse `\\` unconditionally, destroying the UNC prefix of `\\server\share`. |
| `main.lua` | `process:read("*all")` blocks the game thread on the helper. |
| `main.lua` / helper | Two different parsers for `shimloader-log.txt`, with different behaviour. |
| Everywhere | `Fusion.exe` is assumed to be in a folder called exactly `NynrahGhost-Fusion`. |

## Shared code with SmartTV-Live

`src/FusionShimloaderLauncher.cs` in the shipped FusionFix source archive is
byte-for-byte identical to `src/SmartTVLiveBootstrap.cs` in the SmartTV-Live
repository — only the filename differs:

```
cmp FusionFix-0.1.0-GitHub-Source/src/FusionShimloaderLauncher.cs \
    SmartTV-Live/src/SmartTVLiveBootstrap.cs   ->  identical
```

So FusionFix shipped, under a Fusion-sounding name:

- `namespace SmartTVLiveBootstrap`
- a log written to `SmartTV_Live-bootstrap.log` inside the FusionFix folder
- `[SmartTV Live]` as the error prefix shown to FusionFix users
- `RuntimeFiles` listing `yt-dlp.exe`, `yt-dlp-real.exe`, `deno.exe`,
  `ffmpeg\ffmpeg.exe`
- `InstallRuntime`, which the default (argument-less) code path runs — it copies
  a yt-dlp runtime into `Binaries\Win64\yt-dlp`. FusionFix only ever invoked it
  with `--fusion-only`, but the code was present, shipped, and reviewable by
  moderators as part of a mod that has nothing to do with streaming.

FusionFix 0.2.0 has no executable at all, so the sharing is gone by
construction rather than by copying the file a third time.

## What 0.2.0 changes

| Cause | Handling |
| --- | --- |
| 1 — folder name | Own folder name read from `debug.getinfo(...).source`, joined onto the physical mod dir. Any namespace works. |
| 2 — .NET on Linux | No executable. Single Lua script. |
| 3 — stale rebuild cache | Pak/mod-set fingerprint per profile; `LastWrite.bin` deleted when it changes. |
| 4 — path parsing | Environment first, then both `shimloader-log.txt` forms, then own-path derivation. |
| 5 — overlay dropped | Warned about explicitly when the profile uses one. |
| 6 — row-shape mismatch | Detected in Fusion's log and reported with the pak name. |
| process-name collision | Replaced by a timestamped lock file in the FusionFix folder. |
| UNC paths | Leading `\\` preserved. |
| blocking launch | Fusion started detached. |
