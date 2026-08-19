#!/usr/bin/env bash
# Collects everything needed to tell why Fusion did or did not patch the game.
#
#   bash tools/diagnose-fusionfix.sh <profile-root> <win64-dir>
#
# Example:
#   bash tools/diagnose-fusionfix.sh \
#       "$HOME/.config/r2modmanPlus-local/VotV/profiles/Default" \
#       "$HOME/.steam/steam/steamapps/common/VotV/WindowsNoEditor/VotV/Binaries/Win64"

set -u

if [ $# -ne 2 ]; then
    sed -n '2,10p' "$0"
    exit 2
fi

PROFILE_ROOT=$1
WIN64=$2
MOD_DIR="$PROFILE_ROOT/shimloader/mod"
PAK_DIR="$PROFILE_ROOT/shimloader/pak"
CFG_DIR="$PROFILE_ROOT/shimloader/cfg"

section() { printf '\n== %s ==\n' "$1"; }
line() { printf '%-28s%s\n' "$1:" "$2"; }
yesno() { if [ -e "$1" ]; then echo yes; else echo no; fi; }

section 'Layout'
line 'Win64' "$WIN64 (exists=$(yesno "$WIN64"))"
line 'Game exe' "$(yesno "$WIN64/VotV-Win64-Shipping.exe")"
line 'Profile' "$PROFILE_ROOT (exists=$(yesno "$PROFILE_ROOT"))"
line 'shimloader/mod' "$MOD_DIR (exists=$(yesno "$MOD_DIR"))"
line 'shimloader/pak' "$PAK_DIR (exists=$(yesno "$PAK_DIR"))"
line 'shimloader/cfg' "$CFG_DIR (exists=$(yesno "$CFG_DIR"))"

section 'Loader'
line 'dwmapi.dll (proxy)' "$(yesno "$WIN64/dwmapi.dll")   <- override THIS one: WINEDLLOVERRIDES=\"dwmapi=n,b\""
line 'winhttp.dll' "$(yesno "$WIN64/winhttp.dll")   <- BepInEx's DLL, not used by shimloader"
line 'UE4SS.log' "$(yesno "$WIN64/UE4SS.log")"

section 'shimloader arguments actually used'
SHIM_LOG="$WIN64/shimloader-log.txt"
if [ -f "$SHIM_LOG" ]; then
    for argument in --mod-dir --pak-dir --cfg-dir --overlay-dir; do
        value=$(grep -o "\"$argument\"[[:space:]]*,[[:space:]]*\"[^\"]*\"" "$SHIM_LOG" | tail -n 1 | sed 's/.*,[[:space:]]*"//; s/"$//')
        if [ -z "$value" ]; then
            value=$(grep -o -- "$argument[[:space:]]\+\"[^\"]*\"" "$SHIM_LOG" | tail -n 1 | sed 's/.*"\(.*\)"/\1/')
        fi
        if [ -z "$value" ]; then
            line "$argument" '(not present)'
        else
            case "$value" in
                ,|'"'|'') line "$argument" "$value   <<< BROKEN, this is the Fusion path-parsing bug" ;;
                *) line "$argument" "$value" ;;
            esac
        fi
    done
else
    echo "(missing: $SHIM_LOG)"
fi

section 'Installed mods'
[ -d "$MOD_DIR" ] && find "$MOD_DIR" -mindepth 1 -maxdepth 1 -type d -printf '  %f\n' | sort

section 'Installed paks'
for root in "$PAK_DIR" "$(dirname "$(dirname "$WIN64")")/Content/Paks/LogicMods"; do
    if [ -d "$root" ]; then
        echo "  [$root]"
        find "$root" -type f -name '*.pak' -printf '    %10s  %P\n' | sort -k2
    fi
done

section 'Fusion'
if [ -d "$MOD_DIR" ]; then
    found=0
    while IFS= read -r exe; do
        found=1
        root=$(dirname "$exe")
        line 'Fusion root' "$root"
        line '  LastWrite.bin' "$(yesno "$root/LastWrite.bin")   <- present means Fusion thinks it is up to date"
        line '  repak.exe' "$(yesno "$root/repak.exe")"
        patch="$PAK_DIR/$(basename "$root")/FusionPatch_P.pak"
        line '  FusionPatch_P.pak' "$(yesno "$patch")  $patch"
        echo '  --- Fusion log.txt (tail) ---'
        [ -f "$root/log.txt" ] && tail -n 40 "$root/log.txt" | sed 's/^/    /'
    done < <(find "$MOD_DIR" -type f -name 'Fusion.exe')
    [ "$found" -eq 0 ] && echo '  Fusion.exe was not found in this profile.'
fi

section 'FusionFix'
if [ -d "$MOD_DIR" ]; then
    found=0
    while IFS= read -r root; do
        found=1
        line 'FusionFix root' "$root"
        line '  main.lua' "$(yesno "$root/Scripts/main.lua")"
        line '  enabled.txt' "$(yesno "$root/enabled.txt")"
        echo '  --- FusionFix.log (tail) ---'
        [ -f "$root/FusionFix.log" ] && tail -n 40 "$root/FusionFix.log" | sed 's/^/    /'
    done < <(find "$MOD_DIR" -mindepth 1 -maxdepth 1 -type d -name '*FusionFix*')
    [ "$found" -eq 0 ] && echo '  FusionFix is not installed in this profile.'
fi
