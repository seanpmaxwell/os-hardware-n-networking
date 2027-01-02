#!/bin/bash
# Makes the macOS login screen use the same monitor rotation and positions as
# the admin account that runs this.
#
#   bash match-login-layout-to-current.sh           apply (asks for your password)
#   bash match-login-layout-to-current.sh --check   show what would change, change nothing
#   bash match-login-layout-to-current.sh --undo    restore the most recent backup
#
# Add --resolution to also match resolution, scale and refresh rate. It goes with
# --check too:
#
#   bash match-login-layout-to-current.sh --resolution --check
#   bash match-login-layout-to-current.sh --resolution
#
# After changing how your monitors are arranged:
#   1. Set them up in your admin account, with the lid the way you log in. If you
#      log in both ways, do it once with the lid open and once with it closed.
#   2. Run the --check command, and read what it would change.
#   3. Run it again without --check, then choose Restart. Don't use Log Out.
#
# macOS saves one layout per combination of monitors. Every combination that both
# the login screen and your account know is compared, connected or not. Without
# --resolution, ones with a different resolution or scale are left alone, as
# positions depend on those.
#
# Unofficial workaround, based on fix-login-rotation.sh. Shares its backup folder.

export LC_ALL=C
SYS="${SYS_PLIST:-/Library/Preferences/com.apple.windowserver.displays.plist}"
USR="${USR_PLIST:-$(ls -t "$HOME"/Library/Preferences/ByHost/com.apple.windowserver.displays.*.plist 2>/dev/null | head -1)}"
PB="${PLISTBUDDY:-/usr/libexec/PlistBuddy}"
BACKUPS="$HOME/login-rotation-backups"

die() { echo "Stopped: $*" >&2; exit 1; }
get() { "$PB" -c "Print $2" "$1" 2>/dev/null; }

install_file() {
  sudo cp "$1" "$SYS" || die "could not write $SYS"
  sudo killall cfprefsd 2>/dev/null
  cmp -s "$1" "$SYS" || die "the file did not save correctly. Run with --undo."
}

# IDs of the monitors in layout $2 of file $1, one per line
uuids() {
  local j=0 u
  while u=$(get "$1" ":DisplaySets:Configs:$2:DisplayConfig:$j:UUID"); do
    echo "$u"; j=$((j + 1))
  done
}

# Position of monitor $3 in layout $2 of file $1
index_of() {
  uuids "$1" "$2" | grep -n -x -F "$3" | head -1 | cut -d: -f1 | awk '{print $1 - 1}'
}

MODE=apply; RES=0
for arg in "$@"; do
  case "$arg" in
    --resolution) RES=1 ;;
    --check|--undo) [ "$MODE" = apply ] || die "use only one of --check and --undo."; MODE=$arg ;;
    *) die "unknown option $arg" ;;
  esac
done
[ "$MODE" != "--undo" ] || [ "$RES" = 0 ] || die "--undo restores everything, so use it on its own."
if [ -z "$SYS_PLIST" ]; then
  [ "$(id -u)" -ne 0 ] || die "run this without sudo. It asks for your password itself."
  [ "$MODE" = "--check" ] || id -Gn | tr ' ' '\n' | grep -qx admin || die "run this from an admin account."
fi
[ -f "$SYS" ] || die "no login screen layout file found."

if [ "$MODE" = "--undo" ]; then
  last=$(ls "$BACKUPS"/displays-*.plist 2>/dev/null | tail -1)
  [ -n "$last" ] || die "no backup found in $BACKUPS"
  install_file "$last"
  echo "Restored $last"
  echo "Now choose Restart from the Apple menu. Don't use Log Out."
  exit 0
fi

[ -n "$USR" ] && [ -f "$USR" ] || die "no layout file found for your account."

TMP=$(mktemp -d) || die "could not make a temporary folder."
trap 'rm -rf "$TMP"' EXIT
NEW="$TMP/new.plist"
cp "$SYS" "$NEW" && chmod u+w "$NEW" || die "could not read the login screen file."

# Names of the settings in the one-monitor file $1
settings() { sed -n "s/^$(printf '\t')<key>\(.*\)<\/key>\$/\1/p" "$1"; }

# Copies everything saved about one monitor from your account into the new file.
# $1 and $2 are its places in the login screen's file and in your account's.
# It goes setting by setting, because plutil's -replace on a list entry adds a
# second entry instead of replacing the first.
copy_monitor() {
  local to from key bad="could not copy a monitor's settings. Nothing was changed."
  to=$(echo "${1#:}" | tr : .); from=$(echo "${2#:}" | tr : .)
  plutil -extract "$from" xml1 -o "$TMP/want.xml" "$USR" >/dev/null 2>&1 &&
    plutil -extract "$to" xml1 -o "$TMP/got.xml" "$NEW" >/dev/null 2>&1 || die "$bad"
  [ -n "$(settings "$TMP/want.xml")" ] || die "$bad"
  for key in $(settings "$TMP/want.xml"); do
    plutil -extract "$from.$key" xml1 -o "$TMP/part.xml" "$USR" >/dev/null 2>&1 &&
      plutil -replace "$to.$key" -xml "$(cat "$TMP/part.xml")" "$NEW" >/dev/null 2>&1 || die "$bad"
  done
  for key in $(settings "$TMP/got.xml"); do
    settings "$TMP/want.xml" | grep -qxF "$key" && continue
    plutil -remove "$to.$key" "$NEW" >/dev/null 2>&1 || die "$bad"
  done
  plutil -extract "$to" xml1 -o "$TMP/got.xml" "$NEW" >/dev/null 2>&1 &&
    cmp -s "$TMP/want.xml" "$TMP/got.xml" || die "$bad"
}

changed=0; skipped=0; matched=0; s=0
while get "$SYS" ":DisplaySets:Configs:$s" >/dev/null; do
  want=$(uuids "$SYS" "$s" | sort)

  # Find your account's layout for exactly the same monitors
  u=0; found=""
  while [ -n "$want" ] && get "$USR" ":DisplaySets:Configs:$u" >/dev/null; do
    if [ "$(uuids "$USR" "$u" | sort)" = "$want" ]; then found=$u; break; fi
    u=$((u + 1))
  done

  if [ -n "$found" ]; then
    matched=$((matched + 1)); edits=""; sizes=""; pairs=""
    for id in $want; do
      a=":DisplaySets:Configs:$s:DisplayConfig:$(index_of "$SYS" "$s" "$id")"
      b=":DisplaySets:Configs:$found:DisplayConfig:$(index_of "$USR" "$found" "$id")"
      pairs="$pairs$a $b
"
      keys="Rotation CurrentInfo:OriginX CurrentInfo:OriginY CurrentInfo:Wide CurrentInfo:High CurrentInfo:Scale"
      [ "$RES" = 0 ] || keys="$keys CurrentInfo:Hz"
      for key in $keys; do
        old=$(get "$SYS" "$a:$key") && new=$(get "$USR" "$b:$key") || die "unexpected file format. Nothing was changed."
        [ "$old" = "$new" ] && continue
        line="$a:$key|$old|$new|$id
"
        case "$key" in
          Rotation|*:OriginX|*:OriginY) edits="$edits$line" ;;
          *) sizes="$sizes$line" ;;
        esac
      done
    done

    names=$(echo "$want" | sed 's/-.*//' | tr '\n' ' ')
    if [ "$RES" = 1 ] && [ -n "$edits$sizes" ]; then
      changed=$((changed + 1))
      echo "Layout $s ( $names): differs."
      while IFS='|' read -r path old new id; do
        [ -n "$path" ] && echo "    monitor ${id%%-*} ${path##*:}: ${old%.*} -> ${new%.*}"
      done <<LIST
$edits$sizes
LIST
      while read -r a b; do
        [ -n "$a" ] && copy_monitor "$a" "$b"
      done <<LIST
$pairs
LIST
      [ "$(uuids "$NEW" "$s")" = "$(uuids "$SYS" "$s")" ] || die "the copy mixed up the monitors. Nothing was changed."
    elif [ -n "$edits" ] && [ -n "$sizes" ]; then
      skipped=$((skipped + 1))
      echo "Layout $s ( $names): left alone, because a resolution or scale differs."
      while IFS='|' read -r path old new id; do
        [ -n "$path" ] && echo "    monitor ${id%%-*} ${path##*:}: login screen ${old%.*}, your account ${new%.*}"
      done <<LIST
$sizes
LIST
    elif [ -n "$edits" ]; then
      changed=$((changed + 1))
      echo "Layout $s ( $names): differs."
      while IFS='|' read -r path old new id; do
        [ -n "$path" ] || continue
        echo "    monitor ${id%%-*} ${path##*:}: ${old%.*} -> ${new%.*}"
        "$PB" -c "Set $path $new" "$NEW" >/dev/null || die "edit failed. Nothing was changed."
        [ "$(get "$NEW" "$path")" = "$new" ] || die "edit did not take. Nothing was changed."
      done <<LIST
$edits
LIST
    fi
  fi
  s=$((s + 1))
done

[ "$s" -gt 0 ] || die "unexpected file format. Nothing was changed."
echo "Checked $s login screen layouts; $matched also exist in your account."

if [ "$changed" = 0 ]; then
  if [ "$skipped" = 0 ]; then
    echo "Already matches. Nothing to do."
  else
    echo "Nothing to change in the other layouts. Add --resolution to include the ones left alone."
  fi
  exit 0
fi
if [ "$MODE" = "--check" ]; then
  echo "Check only: nothing was changed."
  exit 0
fi

plutil -lint "$NEW" >/dev/null || die "the edited file is not valid. Nothing was changed."
BK="$BACKUPS/displays-$(date +%Y%m%d-%H%M%S).plist"
mkdir -p "$BACKUPS" && [ ! -e "$BK" ] && cp "$SYS" "$BK" && cmp -s "$SYS" "$BK" || die "backup failed. Nothing was changed."
install_file "$NEW"
echo
echo "Done. Backup: $BK"
echo "Now choose Restart from the Apple menu. Don't use Log Out for this first one."
