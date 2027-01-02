#!/bin/bash
# Gives the other user accounts on this Mac the same System Settings > Desktop & Dock
# options as the admin account that runs this.
#
#   bash match-other-user-desktop-dock-to-current.sh --check   show what would change
#   bash match-other-user-desktop-dock-to-current.sh           apply to every other account
#   bash match-other-user-desktop-dock-to-current.sh --undo    restore the most recent backups
#
# Add account names to limit it to those, for example:
#
#   bash match-other-user-desktop-dock-to-current.sh --check alice bob
#
# After changing these settings in your admin account:
#   1. Restart, and log in to the admin account only.
#   2. Run the --check command, then run it again without --check.
#
# Copies the Dock's size, position and behavior, desktop and Stage Manager options,
# window tiling, Mission Control and hot corners. It does not copy the apps in the Dock,
# widgets or the default web browser. An option you never changed goes back to the
# macOS default in the other accounts too.

export LC_ALL=C
HOMES="${USERS_DIR:-/Users}"
BACKUPS="$HOME/desktop-dock-backups"
ME=$(id -un)

# Every option this reads or changes: where it is saved, then its name
KEYS="
com.apple.dock tilesize
com.apple.dock largesize
com.apple.dock magnification
com.apple.dock orientation
com.apple.dock mineffect
com.apple.dock minimize-to-application
com.apple.dock autohide
com.apple.dock autohide-delay
com.apple.dock autohide-time-modifier
com.apple.dock launchanim
com.apple.dock show-process-indicators
com.apple.dock show-recents
com.apple.dock showhidden
com.apple.dock mru-spaces
com.apple.dock expose-group-apps
com.apple.dock enterMissionControlByTopWindowDrag
com.apple.dock wvous-tl-corner
com.apple.dock wvous-tl-modifier
com.apple.dock wvous-tr-corner
com.apple.dock wvous-tr-modifier
com.apple.dock wvous-bl-corner
com.apple.dock wvous-bl-modifier
com.apple.dock wvous-br-corner
com.apple.dock wvous-br-modifier
com.apple.WindowManager GloballyEnabled
com.apple.WindowManager AutoHide
com.apple.WindowManager AppWindowGroupingBehavior
com.apple.WindowManager HideDesktop
com.apple.WindowManager StageManagerHideWidgets
com.apple.WindowManager StandardHideDesktopIcons
com.apple.WindowManager StandardHideWidgets
com.apple.WindowManager EnableStandardClickToShowDesktop
com.apple.WindowManager EnableTilingByEdgeDrag
com.apple.WindowManager EnableTopTilingByEdgeDrag
com.apple.WindowManager EnableTilingOptionAccelerator
com.apple.WindowManager EnableTiledWindowMargins
com.apple.spaces spans-displays
NSGlobalDomain AppleSpacesSwitchOnActivate
NSGlobalDomain AppleWindowTabbingMode
NSGlobalDomain AppleActionOnDoubleClick
NSGlobalDomain AppleMiniaturizeOnDoubleClick
NSGlobalDomain NSCloseAlwaysConfirmsChanges
NSGlobalDomain NSQuitAlwaysKeepsWindows
"

die() { echo "Stopped: $*" >&2; exit 1; }

MODE=apply; NAMES=()
for arg in "$@"; do
  case "$arg" in
    --check|--undo) [ "$MODE" = apply ] || die "use only one of --check and --undo."; MODE=$arg ;;
    -*) die "unknown option $arg" ;;
    *[!A-Za-z0-9._-]*) die "\"$arg\" is not an account name." ;;
    *) NAMES+=("$arg") ;;
  esac
done
if [ -z "$USERS_DIR" ]; then
  [ "$(id -u)" -ne 0 ] || die "run this without sudo. It asks for your password itself."
  id -Gn | tr ' ' '\n' | grep -qx admin || die "run this from an admin account."
fi

# Other accounts: the ones named, or everyone with a home folder
if [ "${#NAMES[@]}" -eq 0 ]; then
  for home in "$HOMES"/*; do
    name=${home##*/}
    case "$name" in Shared|Guest|"$ME"|*[!A-Za-z0-9._-]*) continue ;; esac
    [ -d "$home" ] && id -u "$name" >/dev/null 2>&1 && NAMES+=("$name")
  done
  [ "${#NAMES[@]}" -gt 0 ] || die "no other accounts found."
fi
for name in "${NAMES[@]}"; do
  [ "$name" != "$ME" ] || die "$name is the account running this. Name only other accounts."
  id -u "$name" >/dev/null 2>&1 && [ -d "$HOMES/$name" ] || die "no account called $name."
done

TMP=$(mktemp -d) || die "could not make a temporary folder."
trap 'rm -rf "$TMP"' EXIT
umask 077

# Prints each option as: where, name, type, value. "default" means it was never set
READ='printf "%s\n" "$1" | while read -r d k; do
  [ -n "$k" ] || continue
  t=$(defaults read-type "$d" "$k" 2>/dev/null </dev/null) || t=""
  v=$(defaults read "$d" "$k" 2>/dev/null </dev/null) || t=""
  case "$t" in
    *boolean) t=bool; [ "$v" = 1 ] && v=true || v=false ;;
    *integer) t=int ;;
    *float) t=float; v=$(printf "%s" "$v" | awk "{ printf \"%.4f\", \$1 }") ;;
    *string) t=string ;;
    *) t=default; v=- ;;
  esac
  printf "%s\t%s\t%s\t%s\n" "$d" "$k" "$t" "$v"
done'

# Sets each option from lines in that same form
WRITE='while IFS="$(printf "\t")" read -r d k t v; do
  if [ "$t" = default ]; then defaults delete "$d" "$k" >/dev/null 2>&1 </dev/null
  else defaults write "$d" "$k" "-$t" "$v" </dev/null || exit 1; fi
done; exit 0'

/bin/sh -c "$READ" sh "$KEYS" > "$TMP/mine"
grep -qv "$(printf '\tdefault\t')" "$TMP/mine" || die "no Desktop & Dock settings found in your account."

cd / || exit 1   # the other accounts may not be able to open the current folder
sudo -v || die "your password is needed to reach the other accounts."

# The other accounts' settings are read and written AS that account, never as root
as() { local who=$1; shift; sudo -H -u "$who" "$@"; }
read_settings() { as "$1" /bin/sh -c "$READ" sh "$KEYS" </dev/null; }
write_settings() {  # account, file with the settings
  as "$1" /bin/sh -c "$WRITE" < "$2" && read_settings "$1" | cmp -s - "$2"
}
logged_in() { pgrep -u "$1" -x 'loginwindow|Dock|Finder' >/dev/null 2>&1; }

stamp=$(date +%Y%m%d-%H%M%S); done_count=0; problems=0
for name in "${NAMES[@]}"; do
  echo "== $name"

  if [ "$MODE" = "--undo" ]; then
    last=$(ls "$BACKUPS/$name"/settings-*.txt 2>/dev/null | tail -1)
    if [ -z "$last" ]; then echo "   No backup. Skipped."; continue; fi
    if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi
    if write_settings "$name" "$last"; then echo "   Restored $last"; done_count=$((done_count + 1))
    else echo "   FAILED to restore $last"; problems=1; fi
    continue
  fi

  read_settings "$name" > "$TMP/theirs"
  if [ "$(wc -l < "$TMP/theirs")" -ne "$(wc -l < "$TMP/mine")" ]; then echo "   FAILED: could not read its settings. Nothing was changed."; problems=1; continue; fi
  if cmp -s "$TMP/mine" "$TMP/theirs"; then echo "   Already matches."; continue; fi
  paste "$TMP/theirs" "$TMP/mine" | awk -F '\t' '
    function show(t, v) { return t == "default" ? "default" : v }
    $3 != $7 || $4 != $8 { printf "   %s: %s -> %s\n", $2, show($3, $4), show($7, $8) }'

  if [ "$MODE" = "--check" ]; then
    ! logged_in "$name" || echo "   Note: still logged in. Restart before applying."
    continue
  fi
  if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi

  backup="$BACKUPS/$name/settings-$stamp.txt"
  mkdir -p "$BACKUPS/$name" && [ ! -e "$backup" ] && cp "$TMP/theirs" "$backup" && cmp -s "$TMP/theirs" "$backup" ||
    { echo "   FAILED: could not make a backup. Nothing was changed."; problems=1; continue; }
  if write_settings "$name" "$TMP/mine"; then echo "   Done. Backup: $backup"; done_count=$((done_count + 1))
  else echo "   FAILED: the settings did not save correctly. Run --undo $name"; problems=1; fi
done

echo
if [ "$MODE" = "--check" ]; then echo "Check only: nothing was changed."
elif [ "$done_count" -gt 0 ]; then echo "Accounts changed: $done_count. Log in to one to see it."
elif [ "$problems" = 1 ]; then echo "No account was fully updated. See the messages above."
else echo "Nothing was changed."; fi
exit "$problems"
