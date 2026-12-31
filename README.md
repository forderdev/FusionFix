# FusionFix

FusionFix lets several mods add props, shop items and crafting recipes to Voices of the Void 0.9 at the same time.

## Installing

Install it with your mod manager and start the game. Mods made for Fusion or ReFusion work without changes, including their key bindings.

The first start after you add or update mods is slower because FusionFix reads through all of their files. With 74 mods installed this took 14 seconds, plus about 9 seconds on every start. With only a few mods you will hardly notice it.

## Mods that get switched off

Some older mods use parts of the game that have been removed since, and loading them crashes the game. FusionFix finds most of these before they load and switches them off. A window on the main menu then lists them with the reason:

- `made for an older version of the game`: the mod's author has to update it.
- `needs the mod X, which is not installed`: install X and it works again.
- `only X is disabled, the rest works`: one item would crash the game, so only that item was left out.
- `an older version of X` or `brings its own version of X along`: you have the same mod twice and the game would mix the two. VoidMod, for example, is on Thunderstore under two names.
- `clashes with one of the others, works again after a restart`: restart the game once.

If FusionFix switches off a mod that you want to keep, open `FusionFix.ini` in the `cfg` folder of your profile and write the mod's name after `keep_on`. The game may crash because of that mod, of course.

A switched off mod stays installed and its files are left alone, so it comes back as soon as an update fixes it. When you have a mod twice, one of the two paks gets renamed to `.pak.off-by-FusionFix` after you close the game. It gets its old name back if you uninstall the other one. If you uninstall FusionFix while a pak is renamed, delete the `.off-by-FusionFix` at the end of its name or install that mod again. FusionFix doesn't rename any paks while ReFusion is installed, so in that case you have to uninstall one of the two mods yourself.

Damaged mod files get a window of their own. Installing those mods again usually fixes them.

## If Fusion or ReFusion is installed too

A lot of mods have one of these two as a dependency, so your mod manager will probably install them along with the mod.

You can leave the original Fusion installed. The game can't see it as long as FusionFix is there. Its files stay as they are, and it works again when you disable or uninstall FusionFix.

[ReFusion](https://thunderstore.io/c/voices-of-the-void/p/Moddy/ReFusion/) by Moddy hides FusionFix from the game in the same way, because FusionFix 0.3.1 got in its way. If you have ReFusion 1.0.1, FusionFix doesn't start. To use FusionFix, disable or uninstall ReFusion in your mod manager.

FusionFix can also run together with a version of ReFusion that doesn't hide it. ReFusion merges before the game starts, and FusionFix adds the mods that ReFusion skipped. ReFusion may still show its message about skipped mods then. FusionFix leaves ReFusion's files alone.

FusionFix 1.0.0 switched ReFusion off by renaming two of its files. If that happened to you, newer versions give them their names back on the first start, and ReFusion runs again from the next start on.

The two mods treat old mods differently. ReFusion 1.0.1 skips the lists of mods that were made for an older version of the game, and FusionFix repairs them. In a test with nine mods, six of them outdated, ReFusion got 143 of their 353 rows into the game and FusionFix got 348. The other five rows belong to two items that would crash the game.

Fusion and ReFusion both leave a file called `FusionPatch_P.pak` behind, which has an old copy of the game's lists in it. FusionFix renames it if ReFusion isn't installed, but that only works while the game is closed. If you see a minimised command window in the taskbar, it is waiting for you to quit the game and will close by itself.

## If something is still broken

Open `FusionFix-report.txt` in the FusionFix folder of your profile. It lists what each mod added and what is wrong with it:

```
Problems: 2
    SomeMod: recipe "cool_lamp" needs the prop "lamp2", which does not exist
    OtherMod: row "cool_lamp" in list_props was already added by SomeMod, the later one is used
```

FusionFix only looks for missing blueprints, functions, tables and structs, so a mod can still crash the game for some other reason. If two mods each replace the same list completely, only one of them can load, and the report tells you which two. Fusion could also turn `.ogg` files into game sounds, and FusionFix can't do that.

You can ask for help on the [EternityDev Discord](https://discord.gg/eternitydevgames). Tag me in `#votv-modding` and send me `FusionFix.log` and `FusionFix-report.txt`.

## For modders

You can add a prop without the Unreal editor. Put a text file like this one next to your pak and call it `MyMod.fusion.json`:

```json
{
  "add": {
    "list_props": {
      "moon_burger": { "$from": "burger", "displayName": "Moon Burger", "price": 40 }
    },
    "list_store": {
      "moon_burger": { "$from": "burger", "asProp": "moon_burger", "price": 80 }
    }
  }
}
```

`$from` copies a row that already exists, so you only have to write what is different. The same file can change or remove rows of the game and of other mods. While the game is running, `fusion reload` in the console reads your files again and `fusion spawn moon_burger` puts the prop in front of you.

The `_list_props` tables from Fusion still work, so existing mods don't have to be changed. The rest is in `MODDING.md`, which is in the mod's folder.

## Credits

Voices of the Void is made by mrdrnose. NynrahGhost had the idea for Fusion and came up with the `_Content` folder layout. FusionFix has none of Fusion's code or files in it. unreal_shimloader is by Thunderstore and modestimpala.
