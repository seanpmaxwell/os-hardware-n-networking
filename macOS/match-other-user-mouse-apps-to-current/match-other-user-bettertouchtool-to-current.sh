#!/bin/bash
# Gives the other user accounts on this Mac the same BetterTouchTool settings as the
# admin account that runs this.
#
#   bash match-other-user-bettertouchtool-to-current.sh --check   show what would change
#   bash match-other-user-bettertouchtool-to-current.sh           apply to every other account
#   bash match-other-user-bettertouchtool-to-current.sh --undo    restore the most recent backups
#
# Add account names to limit it to those, for example:
#
#   bash match-other-user-bettertouchtool-to-current.sh --check alice bob
#
# After changing BetterTouchTool's settings in your admin account:
#   1. Restart, and log in to the admin account only.
#   2. Quit BetterTouchTool.
#   3. Run the --check command, then run it again without --check.
#   4. Restart.
#
# Copies all its settings, triggers and license, but not its logs, its own backups or
# temporary files. This replaces what the other account has.

export LC_ALL=C COPYFILE_DISABLE=1
HOMES="${USERS_DIR:-/Users}"
BACKUPS="$HOME/bettertouchtool-backups"
ME=$(id -un)

# Everything this touches, relative to a home folder
BTT="Library/Application Support/BetterTouchTool"
BTT_PREFS="Library/Preferences/com.hegenberg.BetterTouchTool.plist"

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

# An open app can hold changes it hasn't saved yet
OPEN=0
pgrep -u "$ME" -f 'BetterTouchTool[^/]*\.app/Contents/MacOS/' >/dev/null 2>&1 && OPEN=1
[ "$OPEN" = 0 ] || [ "$MODE" != apply ] || die "quit BetterTouchTool in this account first."

TMP=$(mktemp -d) || die "could not make a temporary folder."
trap 'rm -rf "$TMP"' EXIT
umask 077

[ -d "$HOME/$BTT" ] && [ -f "$HOME/$BTT_PREFS" ] || die "no BetterTouchTool settings found in your account."

# The other accounts' files are read and written AS that account, never as root,
# so nothing inside its home folder can redirect a change somewhere else.
as() { local who=$1; shift; sudo -H -u "$who" env COPYFILE_DISABLE=1 LC_ALL=C "$@"; }

# Fingerprint of the settings at path $2 in home folder $1, skipping what isn't copied
PRINT='cd "$1" 2>/dev/null && [ -e "$2" ] && find "$2" -type f ! -path "*/BetterTouchTool/Logs/*" ! -path "*/BetterTouchTool/Backups/*" ! -name "*_tmp_backup*" ! -name "btt_data_store*-shm" ! -name btt_usage_v2.plist ! -name .DS_Store -exec cksum {} + | sort'

# Builds in folder $2 what the other account should end up with
stage() {
  local out=$2
  WHY="BetterTouchTool's files could not be copied"
  mkdir -p "$out/${BTT%/*}" "$out/${BTT_PREFS%/*}" || return 1
  (cd "$HOME" && tar -cf - --exclude '*/BetterTouchTool/Logs' --exclude '*/BetterTouchTool/Backups' \
    --exclude '*_tmp_backup*' --exclude 'btt_data_store*-shm' --exclude btt_usage_v2.plist --exclude .DS_Store \
    "$BTT" "$BTT_PREFS") | (cd "$out" && tar -xf -) || return 1
}

same_files() {  # account, prepared folder, path
  /bin/sh -c "$PRINT" sh "$2" "$3" > "$TMP/want"
  as "$1" /bin/sh -c "$PRINT" sh "$HOMES/$1" "$3" </dev/null > "$TMP/have" 2>/dev/null
  cmp -s "$TMP/want" "$TMP/have"
}

# Replaces the given paths in account $1 with the contents of archive $2
replace() {
  local who=$1 archive=$2; shift 2
  as "$who" /bin/sh -c 'umask 077; cd "$1" || exit 1; shift; for p; do rm -rf "$p" || exit 1; done; tar -xpf -' \
    sh "$HOMES/$who" "$@" < "$archive" || return 1
  sudo pkill -u "$who" -x cfprefsd 2>/dev/null
  return 0
}
logged_in() { pgrep -u "$1" -x 'loginwindow|Dock|Finder' >/dev/null 2>&1; }

cd / || exit 1   # the other accounts may not be able to open the current folder
sudo -v || die "your password is needed to reach the other accounts."
stamp=$(date +%Y%m%d-%H%M%S); done_count=0; problems=0
for name in "${NAMES[@]}"; do
  echo "== $name"

  if [ "$MODE" = "--undo" ]; then
    last=$(ls "$BACKUPS/$name"/settings-*.tar 2>/dev/null | tail -1)
    if [ -z "$last" ]; then echo "   No backup. Skipped."; continue; fi
    if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi
    paths=(); while IFS= read -r p; do paths+=("$p"); done < "${last%.tar}.list"
    if [ "${#paths[@]}" -gt 0 ] && replace "$name" "$last" "${paths[@]}"; then echo "   Restored $last"; done_count=$((done_count + 1))
    else echo "   FAILED to restore $last"; problems=1; fi
    continue
  fi

  home="$HOMES/$name"; rm -rf "$TMP/stage"; mkdir "$TMP/stage"
  stage "$name" "$TMP/stage" || { echo "   FAILED: $WHY. Nothing was changed."; problems=1; continue; }

  if same_files "$name" "$TMP/stage" "$BTT" && same_files "$name" "$TMP/stage" "$BTT_PREFS"; then echo "   Already matches."; continue; fi
  echo "   Differs."
  paths=("$BTT" "$BTT_PREFS")

  if [ "$MODE" = "--check" ]; then
    ! logged_in "$name" || echo "   Note: still logged in. Restart before applying."
    continue
  fi
  if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi

  # Back up what is there now. The list says which paths to clear when undoing.
  backup="$BACKUPS/$name/settings-$stamp.tar"
  mkdir -p "$BACKUPS/$name" && [ ! -e "$backup" ] && printf '%s\n' "${paths[@]}" > "${backup%.tar}.list" &&
    as "$name" /bin/sh -c 'cd "$1" || exit 1; shift; n=$#; while [ $n -gt 0 ]; do p=$1; shift; [ ! -e "$p" ] || set -- "$@" "$p"; n=$((n - 1)); done
      if [ $# -gt 0 ]; then tar -cf - "$@"; else tar -cf - -T /dev/null; fi' sh "$home" "${paths[@]}" </dev/null > "$backup" &&
    tar -tf "$backup" >/dev/null 2>&1 ||
    { rm -f "$backup" "${backup%.tar}.list"; echo "   FAILED: could not make a backup. Nothing was changed."; problems=1; continue; }

  (cd "$TMP/stage" && tar -cf "$TMP/new.tar" "${paths[@]}") || { echo "   FAILED: could not pack the settings. Nothing was changed."; problems=1; continue; }
  ok=1; replace "$name" "$TMP/new.tar" "${paths[@]}" || ok=0
  for p in "${paths[@]}"; do same_files "$name" "$TMP/stage" "$p" || ok=0; done
  if [ "$ok" = 1 ]; then echo "   Done. Backup: $backup"; done_count=$((done_count + 1))
  else echo "   FAILED: the settings did not save correctly. Run --undo $name"; problems=1; fi
done

echo
if [ "$MODE" = "--check" ]; then
  echo "Check only: nothing was changed."
  [ "$OPEN" = 0 ] || echo "Quit BetterTouchTool in this account before applying."
elif [ "$done_count" -gt 0 ]; then echo "Accounts changed: $done_count. Now choose Restart from the Apple menu, before logging in to them."
else echo "Nothing was changed."; fi
exit "$problems"
