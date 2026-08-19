# Linux, Proton and Steam Deck

## The DLL override is `dwmapi`, not `winhttp`

unreal-shimloader installs its proxy as `dwmapi.dll` next to
`VotV-Win64-Shipping.exe`. You can confirm this in the package itself — the
shimloader install rule copies `dwmapi.dll` — and in your own game folder, where
`VotV/Binaries/Win64/dwmapi.dll` appears after shimloader is installed.

`winhttp` is what BepInEx uses. Overriding it does nothing here: Wine keeps
loading the system `dwmapi.dll`, shimloader never initialises, and **no mods
load at all**. Some guides still quote the BepInEx line; ignore them for VotV.

Steam launch options:

```
WINEDLLOVERRIDES="dwmapi=n,b" %command% --mod-dir "Z:/home/YOU/.config/r2modmanPlus-local/VotV/profiles/Default/shimloader/mod" --pak-dir "Z:/home/YOU/.config/r2modmanPlus-local/VotV/profiles/Default/shimloader/pak" --cfg-dir "Z:/home/YOU/.config/r2modmanPlus-local/VotV/profiles/Default/shimloader/cfg"
```

Notes:

- Replace `YOU` in **every** path. A mixed line — your own home directory in one
  argument and someone else's in another — resolves to a directory that does not
  exist, and shimloader loads nothing from it.
- The `Z:/` prefix is required. It is how Wine reaches the Linux filesystem root.
- Keep the forward slashes. Shimloader normalises them.
- `--overlay-dir` is optional and best left out; see below.

## "Command failed: VotV.exe … command not found"

```
Command failed: "VotV.exe" "--mod-dir" "/home/…/shimloader/mod" …
/bin/sh: line 1: VotV.exe: command not found
```

This is r2modman trying to run the Windows executable directly through your
shell. It is not a FusionFix or Fusion error. Either point r2modman's game
directory at the real install and let it use Proton, or use the launch options
above and start the game from Steam instead of from the mod manager.

## No .NET needed

FusionFix is a Lua script and nothing else, so there is nothing extra to install
in the Wine prefix. Version 0.1.0 shipped a small .NET program instead, which a
Proton prefix has no runtime for — that is why it silently did nothing on Linux.

Fusion itself is still a Windows executable and still runs under Proton.

## `--overlay-dir` and Fusion restarts

Fusion restarts VotV after it rebuilds the datatables, and it rebuilds the
command line with only `--mod-dir`, `--pak-dir` and `--cfg-dir`. Anything routed
through `shimloader/overlay` is gone for that session. Prefer mods that install
into `shimloader/mod`. FusionFix logs a warning when it sees an overlay
directory so the disappearance is not a mystery.

## Collecting diagnostics

```bash
bash tools/diagnose-fusionfix.sh "$HOME/.config/r2modmanPlus-local/VotV/profiles/Default" "/path/to/VotV/WindowsNoEditor/VotV/Binaries/Win64"
```

It prints the shimloader arguments actually used, whether the proxy DLL is in
place, what FusionFix resolved, and the tail of Fusion's log.
