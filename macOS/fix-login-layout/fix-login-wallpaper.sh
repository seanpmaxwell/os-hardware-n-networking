#!/bin/bash
# Lets the macOS login screen show an account's wallpaper instead of the default.
#
#   bash fix-login-wallpaper.sh           apply (asks for your password)
#   bash fix-login-wallpaper.sh --check   show what the login screen can't read, change nothing
#   bash fix-login-wallpaper.sh --undo    remove the access again
#
# macOS keeps a copy of each account's wallpaper in /var/db/Wallpapers. The login
# screen runs as _securityagent, and shows the default if it can't read that folder.
# This gives _securityagent read-only access to it. Owners and modes stay the same,
# and other accounts still can't read it.
#
# With FileVault on, the first screen after a restart always shows the default, so
# log in and then log out to see the result. Run --check again after a macOS update.
#
# Exit code: 0 fine, 1 the login screen is blocked, 2 could not check or change it.
#
# Unofficial workaround. Based on login-wallpaper-fix.sh by tonyreeldev:
# https://github.com/tonyreeldev/macos-login-wallpaper-fix
# That script's license, which must stay with any copy of this one:
#
#   MIT License
#
#   Copyright (c) 2026 Tony Reel
#
#   Permission is hereby granted, free of charge, to any person obtaining a copy
#   of this software and associated documentation files (the "Software"), to deal
#   in the Software without restriction, including without limitation the rights
#   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
#   copies of the Software, and to permit persons to whom the Software is
#   furnished to do so, subject to the following conditions:
#
#   The above copyright notice and this permission notice shall be included in all
#   copies or substantial portions of the Software.
#
#   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
#   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
#   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
#   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
#   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
#   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
#   SOFTWARE.

[ -n "$WP_DIR" ] || PATH=/usr/bin:/bin:/usr/sbin:/sbin
WHO=_securityagent
DIR="${WP_DIR:-/private/var/db/Wallpapers}"
DIR_ACE="user:$WHO allow list,search,readattr,readextattr,readsecurity,directory_inherit"
NEW_ACE="user:$WHO allow read,readattr,readextattr,readsecurity,file_inherit,only_inherit"
FILE_ACE="user:$WHO allow read,readattr,readextattr,readsecurity"
MODE="${1:-apply}"

die() { echo "Stopped: $*" >&2; exit 2; }

# Lists the wallpaper copies. Returns 1 if the login screen can't read one of them.
check() {
  local f found=0 blocked=0
  while IFS= read -r f; do
    found=1
    if sudo -u "$WHO" /bin/test -r "$f" </dev/null; then
      echo "OK       $f"
    else
      echo "BLOCKED  $f"; blocked=1
    fi
  done < <(sudo find "$DIR" -mindepth 2 -maxdepth 2 -type f -name Wallpaper.png)
  [ "$found" = 1 ] || die "no wallpaper copies found. Set your wallpaper again, then retry."
  return "$blocked"
}

# Removes every access entry that names $WHO, and counts them in $removed
remove_access() {
  local p n
  removed=0
  while IFS= read -r p; do
    while n=$(sudo ls -lde "$p" </dev/null | sed -nE "s/^ *([0-9]+): user:$WHO .*/\1/p" | head -1); [ -n "$n" ]; do
      sudo chmod -a# "$n" "$p" </dev/null || return 1
      removed=$((removed + 1))
    done
  done < <(sudo find "$DIR" \( -type d -o -type f \))
}

add_access() {
  remove_access &&
    sudo find "$DIR" -type d -exec chmod +a "$DIR_ACE" {} \; -exec chmod +a "$NEW_ACE" {} \; &&
    sudo find "$DIR" -type f -exec chmod +a "$FILE_ACE" {} \;
}

[ "$#" -le 1 ] || die "use only one option."
case "$MODE" in apply|--check|--undo) ;; *) die "unknown option $MODE" ;; esac
if [ -z "$WP_DIR" ]; then
  [ "$(id -u)" -ne 0 ] || die "run this without sudo. It asks for your password itself."
  id -Gn | tr ' ' '\n' | grep -qx admin || die "run this from an admin account."
fi
[ -d "$DIR" ] && [ ! -L "$DIR" ] || die "$DIR was not found."
sudo -v || die "your password is needed to read that folder."

if [ "$MODE" = "--undo" ]; then
  remove_access || die "could not remove all of the access. Run --undo again."
  if [ "$removed" = 0 ]; then echo "Nothing to undo."; else echo "Undone. The login screen's access was removed."; fi
  exit 0
fi

# If this fails for a file everyone can read, BLOCKED below would mean nothing
sudo -u "$WHO" /bin/test -r /etc/hosts || die "could not test as $WHO. Nothing was changed."

check; blocked=$?
echo
if [ "$blocked" = 0 ]; then echo "The login screen can read every wallpaper. Nothing to do."; exit 0; fi
if [ "$MODE" = "--check" ]; then
  echo "Check only: nothing was changed. Run it without --check to fix this."
  exit 1
fi

add_access || die "could not add all of the access. Run with --undo."
check || die "the login screen is still blocked. Run with --undo."
echo
echo "Done. Now choose Restart from the Apple menu, log in, then log out to see it."
