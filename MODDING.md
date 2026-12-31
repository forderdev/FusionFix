# Making mods with FusionFix

You can add rows to the game's lists with a text file or with a cooked table like the ones Fusion used. A mod can have both.

A text file is enough if your prop uses a mesh or blueprint that already exists in the game or in your pak.

Add `forder-FusionFix-1.0.2` to the dependencies in your `manifest.json`.

## Text files

The file has to end with `.fusion.json` and goes into the same folder as your pak. In your Thunderstore zip it looks like this:

```
manifest.json
icon.png
README.md
pak/MyMod.pak              if you have one
pak/MyMod.fusion.json
```

Save it as UTF-8. You can write comments with `//` and leave a comma after the last entry.

### Adding rows

```json
{
  "add": {
    "list_props": {
      "moon_burger": {
        "$from": "burger",
        "displayName": "Moon Burger",
        "description": "Tastes like dust.",
        "price": 40,
        "massMultiply": 0.5
      }
    },
    "list_store": {
      "moon_burger": { "$from": "burger", "asProp": "moon_burger", "price": 80 }
    },
    "list_craftRecipes": {
      "moon_burger": {
        "$from": "kerfuro_col_r",
        "ingredients": ["burger", "coal"],
        "result": ["moon_burger"]
      }
    }
  }
}
```

The names under `add` are the game's tables. Below each table are your rows, and in each row are its columns.

`$from` copies another row of the same table, and your columns are written over the copy. Without `$from`, every column that you leave out is empty.

Assets from your pak are written as paths, for example `"mesh": "/Game/Mods/MyMod/lamp.lamp"`. A blueprint goes into `spawnAsObject` with its class: `"/Game/Mods/MyMod/prop_lamp.prop_lamp_C"`.

### Changing and removing rows

```json
{
  "patch": { "list_props": { "taco": { "price": 1 } } },
  "remove": { "list_craftRecipes": ["kerftv"] }
}
```

`patch` only changes the columns you write down, so two mods can change different things about the same prop.

### Lua

Use a file that ends with `.fusion.lua` if you have to calculate something or check for another mod:

```lua
return function(fusion)
    -- half price
    for _, name in ipairs({ "burger", "taco" }) do
        fusion.patch("list_props", name, { price = fusion.get("list_props", name, "price") // 2 })
    end
    if fusion.has("list_props", "prop_plasmaChat") then
        fusion.log("SmartTV is installed")
    end
end
```

These are all of the functions:

```
fusion.add(table, row, { columns })      the same as in JSON, ["$from"] = "row" works too
fusion.patch(table, row, { columns })
fusion.remove(table, row)
fusion.has(table, row)                   true or false
fusion.get(table, row, column)           the value
fusion.rows(table)                       a list of the row names
fusion.log(text)                         writes to FusionFix.log
```

`has`, `get` and `rows` can see the game's own rows and the rows from cooked tables. They can't see changes from text files, because those are made after all of the files have been read.

## Console commands

Open the console and type `fusion` followed by one of these:

```
fusion status                    what was merged, and every problem
fusion reload                    read the .fusion.json and .fusion.lua files again
fusion find <text>               search the props by name
fusion columns <table>           column names and types
fusion dump <table> [row]        write rows as JSON that you can paste into your file
fusion spawn <prop> [amount]     put a prop in front of you
```

After you save your file, `fusion reload` applies new and changed rows right away. You have to restart the game to get back a row that you removed, to get rid of a row that you added, or if you changed something in a pak.

`fusion dump list_store` without a row writes the whole table to a file in the FusionFix folder. The texts in it are in the language the game is set to, so switch to English first if you want to copy them.

## The game's tables

They are in `/Game/main/datatables/`. `list_props` has everything that can be picked up or spawned, `list_store` is the shop and `list_craftRecipes` has the workbench recipes. Some others are `list_food`, `list_equipment`, `list_tools`, `list_weapons`, `list_signals`, `list_emailText` and `list_achievements`.

For a table in a different folder, write its full path, for example `"/Game/Mods/Other/things.things"`.

If you set `hidden` to `true` in `list_props`, the prop is only in the sandbox spawn menu while the player is flying. The column doesn't do anything else.

## Cooked tables

These work the way they did in Fusion. Make a DataTable with the game's row struct, put only your own rows in it and cook it to this path:

```
VotV/Content/Mods/<YourMod>/_Content/main/datatables/_list_props.uasset
```

FusionFix adds the rows to `/Game/main/datatables/list_props`. The path after `_Content` is the path of the game's table, and the file name has an underscore in front. This works for all tables.

A `_list_props` in some other folder called `datatables` is merged too if the game has a table with that name and yours was made for the current version of the game. Please use `_Content` for new mods.

Don't put a full copy of `list_props` in your pak. It would replace the game's table and the rows of other mods.

## Order

Cooked tables are merged first. Then FusionFix goes through the text files of all mods and does every `add`, then every `patch` and then every `remove`, so you can patch rows from any other mod. Mods are sorted by the name of their folder.

If two cooked tables have a row with the same name, the later one is used and the report mentions it. A text file can't add a row that exists already, so use `patch` for that. A name like `forder_lamp` is much less likely to be taken than `lamp`.

## Checking your mod

Type `fusion status` once before you publish your mod. It shows props without a mesh or blueprint, recipes and shop items for props that don't exist, unknown columns and values of the wrong type. If your prop shows up as `error`, check its paths for a typo first.

### Why a mod gets switched off

The game crashes when it loads a blueprint and something the blueprint was built on doesn't exist anymore. FusionFix switches a mod off in these cases:

- The parent class of its `ModActor` is gone, or a function that the blueprint overrides is. This is also checked for blueprints that get loaded together with the `ModActor`.
- Its `ModActor` uses a struct that doesn't exist and never checks whether the mod that the struct belongs to is installed. `IsValid` or a cast counts as a check.
- It adds rows to a table that the game doesn't have.
- All of the rows in one of its tables would crash the game.

If only some of the rows would crash the game, those are left out and the mod stays on. The report has the name of the missing class, function or struct. To fix the mod, open your project with the current game files, repair the blueprint and cook it again.

Only cook your own folder. If your pak has a copy of VoidMod or some other mod in it, the game mixes that copy with the installed version and mods that depend on it can crash. FusionFix puts such a pak aside.

## Key bindings

Put the `DefaultInput.ini` from your project into the zip as `cfg/<YourMod>_DefaultInput.ini`. FusionFix also finds it inside your pak, but players can only change it if it is in `cfg`. The `+ActionMappings` and `+AxisMappings` lines are added unless the player has already bound something to that name.

## For other Lua mods

`ModRef:GetSharedVariable("FusionFix")` returns the version of FusionFix after everything has been merged. Before that it returns nil.
