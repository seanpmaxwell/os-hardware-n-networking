#!/bin/bash
# Gives the other user accounts on this Mac the same saved monitor layouts
# (arrangement, rotation, resolution, refresh rate) as the admin account that
# runs this.
#
#   bash match-other-user-layouts-to-current.sh --check      show what would change
#   bash match-other-user-layouts-to-current.sh              apply to every other account
#   bash match-other-user-layouts-to-current.sh --undo       restore the most recent backups
#
# Add account names to limit it to those, for example:
#
#   bash match-other-user-layouts-to-current.sh --check spdev visitor
#
# After changing how your monitors are arranged:
#   1. Set them up in your admin account, once with the lid closed and once with it
#      open if you use both.
#   2. Restart, and log in to the admin account only.
#   3. Run the --check command, then run it again without --check.
#   4. Restart.
#
# This replaces an account's whole layout file, so setups saved only in that account
# are lost from it (they stay in the backup). It doesn't touch the login screen: use
# match-login-layout-to-current.sh for that. Unofficial workaround.

export LC_ALL=C
HOMES="${USERS_DIR:-/Users}"
PB="${PLISTBUDDY:-/usr/libexec/PlistBuddy}"
BACKUPS="$HOME/user-layout-backups"
ME=$(id -un)

die() { echo "Stopped: $*" >&2; exit 1; }
get() { "$PB" -c "Print $2" "$1" 2>/dev/null; }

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

SRC=$(ls -t "$HOME"/Library/Preferences/ByHost/com.apple.windowserver.displays.*.plist 2>/dev/null | head -1)
[ -n "$SRC" ] && [ -r "$SRC" ] || die "no layout file found for your account."
FILE=${SRC##*/}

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
cp "$SRC" "$TMP/mine.plist" && plutil -lint "$TMP/mine.plist" >/dev/null || die "your account's layout file is not valid."
get "$TMP/mine.plist" ":DisplaySets:Configs:0" >/dev/null || die "unexpected file format in your account's layout file."
cd / || exit 1   # the other accounts may not be able to open the current folder
sudo -v || die "your password is needed to reach the other accounts."

# The other accounts' files are read and written AS that account, never as root,
# so nothing inside its home folder can redirect the change somewhere else.
read_file() { sudo -u "$1" cat "$2" 2>/dev/null; }
write_file() {  # account, new contents, target
  sudo -u "$1" /bin/sh -c 'umask 077; cat > "$1.new" && mv -f "$1.new" "$1"' sh "$3" < "$2" || return 1
  sudo pkill -u "$1" -x cfprefsd 2>/dev/null
  read_file "$1" "$3" | cmp -s - "$2"
}
logged_in() { pgrep -u "$1" -x 'loginwindow|Dock|Finder' >/dev/null 2>&1; }

# One line per monitor: layout, ID, rotation, left, top, width, height, scale, Hz
dump() {
  local c=0 d k id line p
  while get "$1" ":DisplaySets:Configs:$c" >/dev/null; do
    d=0
    while k=":DisplaySets:Configs:$c:DisplayConfig:$d"; id=$(get "$1" "$k:UUID"); do
      line="$c ${id%%-*}"
      for p in Rotation CurrentInfo:OriginX CurrentInfo:OriginY CurrentInfo:Wide CurrentInfo:High CurrentInfo:Scale CurrentInfo:Hz; do
        line="$line $(get "$1" "$k:$p" || echo -)"
      done
      echo "$line"; d=$((d + 1))
    done
    c=$((c + 1))
  done
}

# Says which setups differ and which would be lost. $1 mine, $2 theirs
compare() {
  awk '
    function add(f, c, id, rest,    i, j, t, n) {
      n = ++num[f, c]; row[f, c, n] = id " " rest
      for (i = n; i > 1 && row[f, c, i] < row[f, c, i-1]; i--) { t = row[f, c, i]; row[f, c, i] = row[f, c, i-1]; row[f, c, i-1] = t }
      if (c + 1 > top[f]) top[f] = c + 1
    }
    { f = (FILENAME == ARGV[1]) ? "M" : "T"; rest = ""
      for (i = 3; i <= NF; i++) rest = rest " " ($i == "-" ? "-" : $i + 0)
      add(f, $1, $2, rest) }
    function load(f,    c, i, k, v, p) {
      for (c = 0; c < top[f]; c++) {
        if (!num[f, c]) continue
        k = v = ""
        for (i = 1; i <= num[f, c]; i++) { split(row[f, c, i], p, " "); k = k (i > 1 ? " + " : "") p[1]; v = v row[f, c, i] ";" }
        if (!((f, k) in val)) { val[f, k] = v; key[f, ++keys[f]] = k }
      }
    }
    END {
      load("M"); load("T")
      for (i = 1; i <= keys["M"]; i++) {
        k = key["M", i]
        if (!(("T", k) in val)) print "   added:    " k
        else if (val["T", k] != val["M", k]) print "   updated:  " k
        else same++
      }
      for (i = 1; i <= keys["T"]; i++) if (!(("M", key["T", i]) in val)) print "   removed:  " key["T", i] "  (only in this account)"
      printf "   %d already the same\n", same
    }' "$1" "$2"
}

dump "$TMP/mine.plist" > "$TMP/mine"
stamp=$(date +%Y%m%d-%H%M%S); done_count=0; problems=0
for name in "${NAMES[@]}"; do
  target="$HOMES/$name/Library/Preferences/ByHost/$FILE"
  echo "== $name"

  if [ "$MODE" = "--undo" ]; then
    last=$(ls "$BACKUPS/$name"/displays-*.plist 2>/dev/null | tail -1)
    if [ -z "$last" ]; then echo "   No backup. Skipped."; continue; fi
    if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi
    if write_file "$name" "$last" "$target"; then echo "   Restored $last"; done_count=$((done_count + 1))
    else echo "   FAILED to restore $last"; problems=1; fi
    continue
  fi

  if ! read_file "$name" "$target" > "$TMP/theirs.plist" || [ ! -s "$TMP/theirs.plist" ]; then
    echo "   Skipped: no saved layouts. Log in to it once with the monitors connected."; continue
  fi
  if cmp -s "$TMP/mine.plist" "$TMP/theirs.plist"; then echo "   Already matches."; continue; fi
  dump "$TMP/theirs.plist" > "$TMP/theirs"
  compare "$TMP/mine" "$TMP/theirs"
  if [ "$MODE" = "--check" ]; then
    ! logged_in "$name" || echo "   Note: still logged in. Restart before applying."
    continue
  fi
  if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi

  backup="$BACKUPS/$name/displays-$stamp.plist"
  mkdir -p "$BACKUPS/$name" && [ ! -e "$backup" ] && cp "$TMP/theirs.plist" "$backup" && cmp -s "$TMP/theirs.plist" "$backup" ||
    { echo "   FAILED: could not make a backup. Nothing was changed."; problems=1; continue; }
  if write_file "$name" "$TMP/mine.plist" "$target"; then echo "   Done. Backup: $backup"; done_count=$((done_count + 1))
  else echo "   FAILED: the file did not save correctly. Run --undo $name"; problems=1; fi
done

echo
if [ "$MODE" = "--check" ]; then echo "Check only: nothing was changed."
elif [ "$done_count" -gt 0 ]; then echo "Accounts changed: $done_count. Now choose Restart from the Apple menu, before logging in to them."
else echo "Nothing was changed."; fi
exit "$problems"
