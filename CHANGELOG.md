# Changelog

## 1.0.2

- Fixed a possible crash on the main menu while the window with switched off mods is open. FusionFix started a new timer from inside another one, and the mod loader can't always handle that. It has one timer now, which starts with the game.

## 1.0.1

- FusionFix doesn't switch ReFusion off anymore and leaves its files alone.
- FusionFix can run together with ReFusion. ReFusion 1.0.1 hides FusionFix from the game, so for now only ReFusion runs if you have both.
- FusionFix 1.0.0 switched ReFusion off by renaming two of its files. They get their names back on the first start, and a window on the main menu tells you about it.
- The original Fusion is hidden with a `.shim-removed` file now, which is how ReFusion does it too. FusionFix doesn't rename any of Fusion's files anymore, and Fusion is back when you uninstall FusionFix.

## 1.0.0

I rewrote the whole mod. FusionFix does the merging itself now and doesn't need Fusion.

- Mods are merged in memory while the game starts. The game doesn't restart and no patch pak is built.
- Mods made for Fusion or ReFusion work without changes. Their key bindings are read from the `cfg` folder or from the pak.
- Props from older mods get their mesh and price back. The game's lists have changed since those mods were made, and Unreal drops values that don't fit anymore. FusionFix reads them from the mod's file. I tested this with 77 mods from Thunderstore installed at once.
- Mods that would crash the game are switched off and listed on the main menu. If only one item is the problem, only that item is left out.
- If you have two versions of the same mod and they would crash the game, one of them is put aside.
- Damaged mod files are listed on the main menu too.
- Fusion and ReFusion are switched off if they are installed. The `FusionPatch_P.pak` they leave behind is renamed.
- Mods that FusionFix 0.3.1 or ReFusion turned off come back.
- `FusionFix.cfg` is gone. The new `FusionFix.ini` has one setting, `keep_on`, for mods that you don't want switched off.
- The report says more about each mod: props without a mesh, recipes and shop items for props that don't exist, unknown columns and duplicate rows.
- Modders can add, change and remove rows with `.fusion.json` and `.fusion.lua` files.
- There is a `fusion` console command for modders. `MODDING.md` explains it.

## 0.3.1

- Rewritten as a Lua mod that started Fusion with the right folders.
- Made Fusion rebuild its pak when the mod list changed.
- Turned off mods that replaced the same list as Fusion.

## 0.1.0

First release. It didn't work.
