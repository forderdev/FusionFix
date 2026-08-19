# Installing FusionFix 0.2.0

## Before you start

FusionFix does not contain Fusion. Install these first, in the same profile:

1. **Thunderstore-unreal_shimloader** (the mod loader)
2. **NynrahGhost-Fusion 0.8108.3**

If they are missing, FusionFix will say so in its log and do nothing else.

## A — testing the zip locally (r2modman / Thunderstore Mod Manager)

1. Open the mod manager and select your **Voices of the Void** profile.
2. `Settings` → `Profile` → **Import local mod**.
3. Pick `FusionFix-0.2.0-Thunderstore-r2modman.zip`.
4. The manager reads `manifest.json` from the zip, so the name and version fill
   in automatically. Confirm.
5. Make sure FusionFix shows up **enabled** in the mod list, next to
   unreal_shimloader and NynrahGhost-Fusion.
6. Start the game with **Start modded**.

Local import does not pull dependencies automatically — that only happens for
mods installed from the Thunderstore listing. Install shimloader and Fusion by
hand first, as above.

The mod manager may file a locally imported mod under an author name of its own
choosing (`Unknown-FusionFix`, `FusionFix`, or your namespace). FusionFix 0.2.0
works under any of them; that is one of the things 0.1.0 got wrong.

## B — publishing to Thunderstore

Upload the same `FusionFix-0.2.0-Thunderstore-r2modman.zip`. It already
contains everything the site requires at the archive root:

- `manifest.json` — name `FusionFix`, version `0.2.0`, dependencies declared
- `icon.png` — 256×256
- `README.md` — becomes the package page

Set the team/namespace on the upload form. If your namespace is not `forder`,
also update the `forder-FusionFix-0.2.0` line in the SmartTV-Live manifest.

## Checking that it worked

After the first modded launch, open:

```
<profile>/shimloader/mod/<whatever>-FusionFix/FusionFix.log
```

A healthy first run looks like this:

```
FusionFix 0.2.0 starting
package root : …/shimloader/mod/forder-FusionFix
mod dir      : …/shimloader/mod  (environment)
pak dir      : …/shimloader/pak  (environment)
cfg dir      : …/shimloader/cfg  (environment)
fusion root  : …/shimloader/mod/NynrahGhost-Fusion  (default package name)
First run for this profile; forcing a Fusion datatable rebuild.
  invalidated …/NynrahGhost-Fusion/LastWrite.bin
Fusion started with the physical profile paths.
Fusion rebuilds FusionPatch_P.pak and restarts VotV when the datatables changed.
```

Fusion restarting the game once here is normal and expected.

On the next launch, with nothing changed, it should say:

```
Mod/pak set unchanged; leaving Fusion's rebuild decision alone.
```

If it says `Mod/pak set changed` on every single launch, something in the pak
directory is being rewritten each start — send the log.

## If something is wrong

Windows:

```
powershell -ExecutionPolicy Bypass -File tools\Diagnose-FusionFix.ps1 -ProfileRoot "<profile>" -GameDir "<game folder>"
```

Linux / Steam Deck:

```bash
bash tools/diagnose-fusionfix.sh "<profile>" "<game>/VotV/Binaries/Win64"
```

Both print the shimloader arguments actually in use, whether the proxy DLL is
in place, what FusionFix resolved, and the tail of Fusion's own log. See
[LINUX.md](LINUX.md) for the `dwmapi` launch-option detail.
