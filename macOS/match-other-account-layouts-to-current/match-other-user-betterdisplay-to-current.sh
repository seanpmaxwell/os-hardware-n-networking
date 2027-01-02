#!/bin/bash
# Gives the other user accounts on this Mac the same BetterDisplay settings
# (custom EDID, apply automatically, restore on quit, and everything else) as the
# admin account that runs this.
#
#   bash match-other-user-betterdisplay-to-current.sh --check   show what would change
#   bash match-other-user-betterdisplay-to-current.sh           apply to every other account
#   bash match-other-user-betterdisplay-to-current.sh --undo    restore the most recent backups
#
# Add account names to limit it to those, for example:
#
#   bash match-other-user-betterdisplay-to-current.sh --check alice bob
#
# First, once in each account: open BetterDisplay, activate Pro, and set it to open
# at login. Those aren't part of its settings, so this can't copy them.
#
# After changing BetterDisplay's settings in your admin account:
#   1. Restart, and log in to the admin account only.
#   2. Run the --check command, then run it again without --check.
#   3. Restart.
#
# This replaces all of an account's BetterDisplay settings. It uses the "defaults"
# commands from BetterDisplay's own guide to exporting and importing settings.

export LC_ALL=C
HOMES="${USERS_DIR:-/Users}"
APP="pro.betterdisplay.BetterDisplay"
BACKUPS="$HOME/betterdisplay-backups"
ME=$(id -un)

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

# One line per setting in plist $1: its name, a tab, and its value
list() {
  plutil -convert xml1 -o - "$1" 2>/dev/null | awk '
    /^\t<key>/ { if (k != "") print k "\t" v; k = $0; sub(/^\t<key>/, "", k); sub(/<\/key>$/, "", k); v = ""; next }
    /^<\/dict>/ { if (k != "") print k "\t" v; k = ""; next }
    k != "" { gsub(/\t/, ""); v = v $0 }' | sort
}

defaults export "$APP" "$TMP/mine.plist" 2>/dev/null && list "$TMP/mine.plist" > "$TMP/mine"
[ -s "$TMP/mine" ] || die "no BetterDisplay settings found in your account."
grep -qi '^[^	]*edid' "$TMP/mine" || die "your account has no EDID settings in BetterDisplay, so there is nothing useful to copy."

cd / || exit 1   # the other accounts may not be able to open the current folder
sudo -v || die "your password is needed to reach the other accounts."

# The other accounts' settings are read and written AS that account, never as root
read_settings() { sudo -H -u "$1" defaults export "$APP" - 2>/dev/null </dev/null; }
write_settings() {  # account, plist with the new settings
  list "$2" > "$TMP/wanted"
  sudo -H -u "$1" defaults delete "$APP" >/dev/null 2>&1 </dev/null
  sudo -H -u "$1" defaults import "$APP" - < "$2" >/dev/null 2>&1 || return 1
  read_settings "$1" > "$TMP/got.plist" && list "$TMP/got.plist" | cmp -s - "$TMP/wanted"
}
logged_in() { pgrep -u "$1" -x 'loginwindow|Dock|Finder|BetterDisplay' >/dev/null 2>&1; }

stamp=$(date +%Y%m%d-%H%M%S); done_count=0; problems=0
for name in "${NAMES[@]}"; do
  echo "== $name"

  if [ "$MODE" = "--undo" ]; then
    last=$(ls "$BACKUPS/$name"/settings-*.plist 2>/dev/null | tail -1)
    if [ -z "$last" ]; then echo "   No backup. Skipped."; continue; fi
    if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi
    if write_settings "$name" "$last"; then echo "   Restored $last"; done_count=$((done_count + 1))
    else echo "   FAILED to restore $last"; problems=1; fi
    continue
  fi

  read_settings "$name" > "$TMP/theirs.plist"; list "$TMP/theirs.plist" > "$TMP/theirs"
  if [ ! -s "$TMP/theirs" ]; then
    echo "   Skipped: BetterDisplay has no settings there. Open it in that account once first."; continue
  fi
  if cmp -s "$TMP/mine" "$TMP/theirs"; then echo "   Already matches."; continue; fi

  # Names of the settings whose value differs, or that only one account has
  comm -3 "$TMP/mine" "$TMP/theirs" | sed 's/^	//' | cut -f1 | sort -u > "$TMP/diff"
  echo "   $(wc -l < "$TMP/diff" | tr -d ' ') settings differ. About the EDID:"
  if grep -qi edid "$TMP/diff"; then grep -i edid "$TMP/diff" | cut -c1-90 | sed 's/^/      /'; else echo "      none, those already match"; fi
  if [ "$MODE" = "--check" ]; then
    ! logged_in "$name" || echo "   Note: still logged in. Restart before applying."
    continue
  fi
  if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi

  backup="$BACKUPS/$name/settings-$stamp.plist"
  mkdir -p "$BACKUPS/$name" && [ ! -e "$backup" ] && cp "$TMP/theirs.plist" "$backup" && cmp -s "$TMP/theirs.plist" "$backup" ||
    { echo "   FAILED: could not make a backup. Nothing was changed."; problems=1; continue; }
  if write_settings "$name" "$TMP/mine.plist"; then echo "   Done. Backup: $backup"; done_count=$((done_count + 1))
  else echo "   FAILED: the settings did not save correctly. Run --undo $name"; problems=1; fi
done

echo
if [ "$MODE" = "--check" ]; then echo "Check only: nothing was changed."
elif [ "$done_count" -gt 0 ]; then echo "Accounts changed: $done_count. Now choose Restart from the Apple menu, before logging in to them."
else echo "Nothing was changed."; fi
exit "$problems"
