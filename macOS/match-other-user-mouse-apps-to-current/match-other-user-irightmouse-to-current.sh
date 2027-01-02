#!/bin/bash
# Gives the other user accounts on this Mac the same iRightMouse Pro settings as the
# admin account that runs this.
#
#   bash match-other-user-irightmouse-to-current.sh --check   show what would change
#   bash match-other-user-irightmouse-to-current.sh           apply to every other account
#   bash match-other-user-irightmouse-to-current.sh --undo    restore the most recent backups
#
# Add account names to limit it to those, for example:
#
#   bash match-other-user-irightmouse-to-current.sh --check alice bob
#
# First, once in each account: open iRightMouse Pro, turn on its Finder extension and
# allow its folder access. macOS keeps those per account, so this can't copy them.
#
# After changing iRightMouse Pro's settings in your admin account:
#   1. Restart, and log in to the admin account only.
#   2. Quit iRightMouse Pro.
#   3. Run the --check command, then run it again without --check.
#   4. Restart.
#
# Copies the menu setup and templates. Paths to your home folder are changed to the
# other account's.
#
# Terminal may need Full Disk Access (System Settings > Privacy & Security), because
# macOS protects the folder iRightMouse Pro keeps its settings in.

export LC_ALL=C COPYFILE_DISABLE=1
HOMES="${USERS_DIR:-/Users}"
BACKUPS="$HOME/irightmouse-backups"
ME=$(id -un)

# Everything this touches, relative to a home folder
IRM_PREFS="Library/Containers/cn.better365.iRightMousePro/Data/Library/Preferences/cn.better365.iRightMousePro.plist"
IRM_GROUP="Library/Group Containers/4K6FWZU8C4.group.cn.better365.iRightMouse"
IRM_SHARED="$IRM_GROUP/Library/Preferences/4K6FWZU8C4.group.cn.better365.iRightMouse.plist"
IRM_TEMPLATES="$IRM_GROUP/Templates"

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
pgrep -u "$ME" -f 'iRightMouse[^/]*\.app/Contents/MacOS/' >/dev/null 2>&1 && OPEN=1
[ "$OPEN" = 0 ] || [ "$MODE" != apply ] || die "quit iRightMouse Pro in this account first."

TMP=$(mktemp -d) || die "could not make a temporary folder."
trap 'rm -rf "$TMP"' EXIT
umask 077

[ -r "$HOME/$IRM_PREFS" ] && [ -r "$HOME/$IRM_SHARED" ] ||
  die "could not read iRightMouse Pro's settings in your account. Give Terminal Full Disk Access, then try again."

# The other accounts' files are read and written AS that account, never as root,
# so nothing inside its home folder can redirect a change somewhere else.
as() { local who=$1; shift; sudo -H -u "$who" env COPYFILE_DISABLE=1 LC_ALL=C "$@"; }

# Fingerprint of the files at path $2 in home folder $1
PRINT='cd "$1" 2>/dev/null && [ -e "$2" ] && find "$2" -type f ! -name .DS_Store -exec cksum {} + | sort'

# Prints the "config" setting of plist $1 as XML text. It reads the converted file
# rather than using plutil -extract and -insert, which don't handle every kind of value.
config_of() {
  plutil -convert xml1 -o "$TMP/conv.xml" "$1" >/dev/null 2>&1 || return 1
  awk '/^\t<key>/ { on = ($0 == "\t<key>config</key>") } /^<\/dict>/ { on = 0 } on' "$TMP/conv.xml" > "$TMP/conv.txt"
  [ -s "$TMP/conv.txt" ] && cat "$TMP/conv.txt"
}

# Replaces the "config" setting of plist $1 with the XML text in file $2
set_config() {
  plutil -convert xml1 -o "$TMP/conv.xml" "$1" >/dev/null 2>&1 || return 1
  awk -v new="$2" '
    /^\t<key>/ { skip = ($0 == "\t<key>config</key>") }
    /^<\/dict>/ { skip = 0; while ((getline line < new) > 0) print line; done = 1 }
    !skip
    END { exit !done }' "$TMP/conv.xml" > "$TMP/spliced.xml" &&
    plutil -lint "$TMP/spliced.xml" >/dev/null 2>&1 &&
    plutil -convert binary1 -o "$1" "$TMP/spliced.xml" >/dev/null 2>&1
}

# Builds in folder $2 what account $1 should end up with. Explains a failure in $WHY
stage() {
  local who=$1 out=$2 rel from to
  from=$(printf '%s' "$HOME" | sed 's/[.[\*^$#]/\\&/g'); to="$HOMES/$who"
  for rel in "$IRM_PREFS" "$IRM_SHARED"; do
    WHY="this account's ${rel##*/} could not be read"
    mkdir -p "$out/${rel%/*}" && as "$who" cat "$HOMES/$who/$rel" > "$out/$rel" </dev/null || return 1
    WHY="no config setting was found in your ${rel##*/}"
    config_of "$HOME/$rel" > "$TMP/mine.txt" || return 1
    WHY="the paths in ${rel##*/} could not be changed"
    # Also handles paths written as \/Users\/name
    sed -e "s#$from\\([^A-Za-z0-9._-]\\)#$to\\1#g" \
        -e "s#$from\$#$to#" \
        -e "s#$(printf '%s' "$from" | sed 's#/#\\\\/#g')\\([^A-Za-z0-9._-]\\)#$(printf '%s' "$to" | sed 's#/#\\\\/#g')\\1#g" \
        "$TMP/mine.txt" > "$TMP/theirs.txt" || return 1
    WHY="the new config could not be put into ${rel##*/}"
    set_config "$out/$rel" "$TMP/theirs.txt" && config_of "$out/$rel" | cmp -s - "$TMP/theirs.txt" || return 1
  done
  WHY="iRightMouse Pro's templates could not be copied"
  if [ -d "$HOME/$IRM_TEMPLATES" ]; then
    (cd "$HOME" && tar -cf - --exclude .DS_Store "$IRM_TEMPLATES") | (cd "$out" && tar -xf -) || return 1
  fi
}

# Is the iRightMouse Pro menu setup of account $1 the same as in the prepared file $2?
same_config() {
  as "$1" cat "$HOMES/$1/$3" > "$TMP/a.plist" </dev/null 2>/dev/null
  config_of "$TMP/a.plist" > "$TMP/a.txt"
  config_of "$2/$3" > "$TMP/b.txt" && cmp -s "$TMP/a.txt" "$TMP/b.txt"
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

  # Can its protected folders be reached, and has it been opened there?
  home="$HOMES/$name"; ready=0
  if as "$name" test -d "$home/$IRM_GROUP" </dev/null; then
    if as "$name" ls "$home/$IRM_GROUP" "$home/${IRM_PREFS%/*}" </dev/null >/dev/null 2>"$TMP/err"; then
      as "$name" test -f "$home/$IRM_PREFS" </dev/null && as "$name" test -f "$home/$IRM_SHARED" </dev/null && ready=1
    elif grep -qi 'not permitted' "$TMP/err"; then
      echo "   SKIPPED: macOS blocked access. Give Terminal Full Disk Access, then try again."; problems=1; continue
    fi
  fi
  if [ "$ready" = 0 ]; then echo "   Skipped. Open iRightMouse Pro once in this account first."; continue; fi

  rm -rf "$TMP/stage"; mkdir "$TMP/stage"
  stage "$name" "$TMP/stage" || { echo "   FAILED: $WHY. Nothing was changed."; problems=1; continue; }

  if same_config "$name" "$TMP/stage" "$IRM_PREFS" && same_config "$name" "$TMP/stage" "$IRM_SHARED" &&
     same_files "$name" "$TMP/stage" "$IRM_TEMPLATES"; then echo "   Already matches."; continue; fi
  echo "   Differs."
  paths=("$IRM_PREFS" "$IRM_SHARED")
  [ ! -d "$TMP/stage/$IRM_TEMPLATES" ] || paths+=("$IRM_TEMPLATES")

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
  [ "$OPEN" = 0 ] || echo "Quit iRightMouse Pro in this account before applying."
elif [ "$done_count" -gt 0 ]; then echo "Accounts changed: $done_count. Now choose Restart from the Apple menu, before logging in to them."
else echo "Nothing was changed."; fi
exit "$problems"
