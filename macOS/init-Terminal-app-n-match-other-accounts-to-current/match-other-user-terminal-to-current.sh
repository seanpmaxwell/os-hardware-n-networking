#!/bin/bash
# Gives the other user accounts on this Mac the same ~/.zshrc and Terminal app
# settings (profiles, default profile, colors, font) as the admin account that runs this.
#
#   bash match-other-user-terminal-to-current.sh --check   show what would change
#   bash match-other-user-terminal-to-current.sh           apply to every other account
#   bash match-other-user-terminal-to-current.sh --undo    restore the most recent backups
#
# Add account names to limit it to those, for example:
#
#   bash match-other-user-terminal-to-current.sh --check alice bob
#
# Don't keep passwords or API keys in ~/.zshrc: they would be copied to every account.
#
# After changing either one in your admin account:
#   1. Restart, and log in to the admin account only.
#   2. Run the --check command, then run it again without --check.
#
# This replaces an account's ~/.zshrc and all its Terminal settings. Other shell files,
# such as ~/.zprofile, are left alone.

export LC_ALL=C
HOMES="${USERS_DIR:-/Users}"
APP="com.apple.Terminal"
BACKUPS="$HOME/terminal-backups"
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

[ -f "$HOME/.zshrc" ] || die "no .zshrc found in your account."
! command -v zsh >/dev/null || zsh -n "$HOME/.zshrc" || die "your .zshrc has a syntax error, shown above."
cp "$HOME/.zshrc" "$TMP/mine.zshrc" || die "could not read your .zshrc."
defaults export "$APP" "$TMP/mine.plist" 2>/dev/null && list "$TMP/mine.plist" > "$TMP/mine"
[ -s "$TMP/mine" ] || die "no Terminal settings found in your account."

cd / || exit 1   # the other accounts may not be able to open the current folder
sudo -v || die "your password is needed to reach the other accounts."

# The other accounts' files are read and written AS that account, never as root
as() { local who=$1; shift; sudo -H -u "$who" "$@"; }
read_settings() { as "$1" defaults export "$APP" - 2>/dev/null </dev/null; }
write_settings() {  # account, plist with the new settings
  list "$2" > "$TMP/wanted"
  as "$1" defaults delete "$APP" >/dev/null 2>&1 </dev/null
  if [ -s "$TMP/wanted" ]; then as "$1" defaults import "$APP" - < "$2" >/dev/null 2>&1 || return 1; fi
  read_settings "$1" > "$TMP/got.plist"; list "$TMP/got.plist" | cmp -s - "$TMP/wanted"
}
has_zshrc() { as "$1" test -f "$HOMES/$1/.zshrc" </dev/null; }
write_zshrc() {  # account, file with the new contents
  as "$1" /bin/sh -c 'umask 022; cat > "$1.new" && mv -f "$1.new" "$1"' sh "$HOMES/$1/.zshrc" < "$2" &&
    as "$1" cat "$HOMES/$1/.zshrc" </dev/null | cmp -s - "$2"
}
logged_in() { pgrep -u "$1" -x 'loginwindow|Dock|Finder|Terminal' >/dev/null 2>&1; }

stamp=$(date +%Y%m%d-%H%M%S); done_count=0; problems=0
for name in "${NAMES[@]}"; do
  echo "== $name"

  if [ "$MODE" = "--undo" ]; then
    last=$(ls -d "$BACKUPS/$name"/settings-* 2>/dev/null | tail -1)
    if [ -z "$last" ]; then echo "   No backup. Skipped."; continue; fi
    if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi
    ok=1
    if [ -f "$last/zshrc" ]; then write_zshrc "$name" "$last/zshrc" || ok=0
    else as "$name" rm -f "$HOMES/$name/.zshrc" </dev/null || ok=0; fi   # it had none before
    write_settings "$name" "$last/terminal.plist" || ok=0
    if [ "$ok" = 1 ]; then echo "   Restored $last"; done_count=$((done_count + 1))
    else echo "   FAILED to restore $last"; problems=1; fi
    continue
  fi

  rm -f "$TMP/theirs.zshrc"; same=1
  if has_zshrc "$name"; then
    as "$name" cat "$HOMES/$name/.zshrc" </dev/null > "$TMP/theirs.zshrc" || { echo "   FAILED: could not read its .zshrc. Nothing was changed."; problems=1; continue; }
    if cmp -s "$TMP/mine.zshrc" "$TMP/theirs.zshrc"; then echo "   .zshrc: already matches."
    else
      same=0; echo "   .zshrc: differs. Lines only in this account, which would be lost:"
      diff "$TMP/theirs.zshrc" "$TMP/mine.zshrc" | sed -n 's/^< /      /p' | grep '[^ ]' || echo "      none"
    fi
  else same=0; echo "   .zshrc: none yet, would be added."; fi

  read_settings "$name" > "$TMP/theirs.plist"; list "$TMP/theirs.plist" > "$TMP/theirs"
  if cmp -s "$TMP/mine" "$TMP/theirs"; then echo "   Terminal settings: already match."
  elif [ ! -s "$TMP/theirs" ]; then same=0; echo "   Terminal settings: none yet, would be added."
  else same=0; echo "   Terminal settings: $(comm -3 "$TMP/mine" "$TMP/theirs" | sed 's/^	//' | cut -f1 | sort -u | wc -l | tr -d ' ') differ."; fi
  [ "$same" = 0 ] || continue

  if [ "$MODE" = "--check" ]; then
    ! logged_in "$name" || echo "   Note: still logged in. Restart before applying."
    continue
  fi
  if logged_in "$name"; then echo "   SKIPPED: still logged in. Log it out, or restart, and run this again."; problems=1; continue; fi

  backup="$BACKUPS/$name/settings-$stamp"
  mkdir -p "$BACKUPS/$name" && mkdir "$backup" && cp "$TMP/theirs.plist" "$backup/terminal.plist" &&
    { [ ! -f "$TMP/theirs.zshrc" ] || cp "$TMP/theirs.zshrc" "$backup/zshrc"; } ||
    { echo "   FAILED: could not make a backup. Nothing was changed."; problems=1; continue; }
  if write_zshrc "$name" "$TMP/mine.zshrc" && write_settings "$name" "$TMP/mine.plist"; then
    echo "   Done. Backup: $backup"; done_count=$((done_count + 1))
  else echo "   FAILED: the settings did not save correctly. Run --undo $name"; problems=1; fi
done

echo
if [ "$MODE" = "--check" ]; then echo "Check only: nothing was changed."
elif [ "$done_count" -gt 0 ]; then echo "Accounts changed: $done_count. Log in to one and open a new Terminal window to see it."
else echo "Nothing was changed."; fi
exit "$problems"
