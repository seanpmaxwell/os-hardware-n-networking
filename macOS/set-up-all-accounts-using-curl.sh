#!/bin/bash
# Downloads the macOS scripts from the GitHub repo below and runs them in order, so the
# login screen and the other accounts on this Mac match the admin account that runs this.
#
#   bash set-up-all-accounts.sh           show what would change, ask, then apply it
#   bash set-up-all-accounts.sh --check   only show what would change
#
# Add account names to limit it to those, for example:
#
#   bash set-up-all-accounts.sh --check alice bob
#
# What it does, in this order:
#   1. Login layout   login screen layout, other accounts' layouts, BetterDisplay,
#                     Desktop & Dock, login wallpaper
#   2. Mouse apps     BetterTouchTool, iRightMouse Pro
#   3. Terminal       puts .zshrc and terminal-theme.terminal in your home folder, makes
#                     the theme your default, then copies both to the other accounts.
#                     This replaces your .zshrc, after making a backup
#
# Before you start:
#   - Arrange your monitors and set up the apps in this account.
#   - Restart, and log in to this account only.
#   - Quit BetterTouchTool and iRightMouse Pro.
#   - Give Terminal Full Disk Access if you use iRightMouse Pro.
#
# To undo a part, run that script with --undo. They don't share one undo, because each
# only makes a backup when it changes something.
#
# It runs whatever is in the repo. To stay on a version you have read, use its commit ID:
#   REF=<commit> bash set-up-all-accounts.sh

# ---------------------------------------------------------------------------------------
# Downloads, in the order they are used
#
# Each command also works on its own. Copy the part between the quotes and run it: the
# file is saved in the folder you are in. Then run that script with --check first, e.g.
#   bash match-other-user-layouts-to-current.sh --check
# ---------------------------------------------------------------------------------------

# 1. Login layout
GET_LOGIN_LAYOUT="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/fix-login-layout/match-login-layout-to-current.sh"
GET_USER_LAYOUTS="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/fix-login-layout/match-other-user-layouts-to-current.sh"
GET_BETTERDISPLAY="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/fix-login-layout/match-other-user-betterdisplay-to-current.sh"
GET_DESKTOP_DOCK="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/fix-login-layout/match-other-user-desktop-dock-to-current.sh"
GET_LOGIN_WALLPAPER="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/fix-login-layout/fix-login-wallpaper.sh"

# 2. Mouse apps
GET_BETTERTOUCHTOOL="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/match-other-user-mouse-apps-to-current/match-other-user-bettertouchtool-to-current.sh"
GET_IRIGHTMOUSE="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/match-other-user-mouse-apps-to-current/match-other-user-irightmouse-to-current.sh"

# 3. Terminal. The first is saved as new.zshrc, so it can't overwrite your ~/.zshrc
GET_ZSHRC="curl -fsSL -o new.zshrc https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/init-Terminal-app-n-match-other-accounts-to-current/.zshrc"
GET_TERMINAL_THEME="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/init-Terminal-app-n-match-other-accounts-to-current/terminal-theme.terminal"
GET_USER_TERMINALS="curl -fsSLO https://raw.githubusercontent.com/seanpmaxwell/os-hardware-n-networking/main/macOS/init-Terminal-app-n-match-other-accounts-to-current/match-other-user-terminal-to-current.sh"

# ---------------------------------------------------------------------------------------

REF="${REF:-main}"
THEME="terminal-theme.terminal"

die() { echo "Stopped: $*" >&2; exit 1; }
title() { echo; echo "######## $*"; }

# Runs downloaded script $2, called $1 in the summary, with the remaining arguments
step() {
  local label=$1 file=$2 code; shift 2
  title "$label"
  bash "$TMP/$file" "$@" </dev/null; code=$?
  [ "$CHECKING" = 0 ] || return 0   # some scripts exit with 1 when they find a difference
  if [ "$code" = 0 ]; then SUMMARY+=("OK       $label"); else SUMMARY+=("LOOK AT  $label"); problems=1; fi
}
skip() {
  title "$1"; echo "Skipped: not set up in this account."
  [ "$CHECKING" = 1 ] || SUMMARY+=("SKIPPED  $1")
}

# Steps 1 and 2. $@ is --check or nothing
layout_and_mouse() {
  step "Login screen layout" "match-login-layout-to-current.sh" --resolution "$@"
  step "Other accounts' monitor layouts" "match-other-user-layouts-to-current.sh" "$@" "${NAMES[@]}"
  if defaults read pro.betterdisplay.BetterDisplay >/dev/null 2>&1
  then step "BetterDisplay" "match-other-user-betterdisplay-to-current.sh" "$@" "${NAMES[@]}"
  else skip "BetterDisplay"; fi
  step "Desktop & Dock" "match-other-user-desktop-dock-to-current.sh" "$@" "${NAMES[@]}"
  step "Login wallpaper" "fix-login-wallpaper.sh" "$@"

  if [ -d "$HOME/Library/Application Support/BetterTouchTool" ]
  then step "BetterTouchTool" "match-other-user-bettertouchtool-to-current.sh" "$@" "${NAMES[@]}"
  else skip "BetterTouchTool"; fi
  if [ -d "$HOME/Library/Containers/cn.better365.iRightMousePro" ]
  then step "iRightMouse Pro" "match-other-user-irightmouse-to-current.sh" "$@" "${NAMES[@]}"
  else skip "iRightMouse Pro"; fi
}

# Puts the .zshrc and theme in this account. Explains a failure in $WHY
set_up_terminal() {
  local new="$TMP/new.zshrc" stamp n=0
  stamp=$(date +%Y%m%d-%H%M%S)
  if ! cmp -s "$new" "$HOME/.zshrc"; then
    WHY="your .zshrc could not be backed up and replaced"
    if [ -e "$HOME/.zshrc" ]; then
      cp "$HOME/.zshrc" "$HOME/.zshrc.backup-$stamp" || return 1
      echo "Your old .zshrc is now ~/.zshrc.backup-$stamp"
    fi
    cp "$new" "$HOME/.zshrc" || return 1
  fi

  WHY="the theme could not be saved to your home folder"
  cp "$TMP/$THEME" "$HOME/$THEME" || return 1

  # Import it only if Terminal has no profile with that name, to avoid a duplicate
  WHY="Terminal could not import the theme"
  if [ "$(theme_exists)" != true ]; then
    open -a Terminal "$HOME/$THEME" || return 1
    until [ "$(theme_exists)" = true ]; do n=$((n + 1)); [ "$n" -le 10 ] || return 1; sleep 1; done
  fi
  WHY="the theme could not be made the default"
  osascript -e "tell application \"Terminal\" to set default settings to settings set \"$PROFILE\"" \
            -e "tell application \"Terminal\" to set startup settings to settings set \"$PROFILE\"" >/dev/null || return 1
  n=0
  until [ "$(defaults read com.apple.Terminal "Default Window Settings" 2>/dev/null)" = "$PROFILE" ]; do
    n=$((n + 1)); [ "$n" -le 10 ] || return 1; sleep 1
  done
  echo "Your .zshrc is ready, and \"$PROFILE\" is the default Terminal profile."
}
theme_exists() { osascript -e "tell application \"Terminal\" to exists settings set \"$PROFILE\"" 2>/dev/null; }

main() {
  CHECKING=0; ONLY_CHECK=0; NAMES=(); SUMMARY=(); problems=0
  local arg cmd f pid answer lost from="/main/" to="/$REF/"
  for arg in "$@"; do
    case "$arg" in
      --check) ONLY_CHECK=1 ;;
      -*) die "unknown option $arg" ;;
      *[!A-Za-z0-9._-]*) die "\"$arg\" is not an account name." ;;
      *) NAMES+=("$arg") ;;
    esac
  done

  case "$REF" in *[!A-Za-z0-9._-]*) die "REF should be a branch, tag or commit ID." ;; esac

  # Find anything that would make a step fail before changing anything
  [ "$(uname)" = Darwin ] || die "this only works on a Mac."
  [ "$(id -u)" -ne 0 ] || die "run this without sudo. It asks for your password itself."
  id -Gn | tr ' ' '\n' | grep -qx admin || die "run this from an admin account."
  for arg in "${NAMES[@]}"; do
    [ "$arg" != "$(id -un)" ] || die "$arg is the account running this. Name only other accounts."
    id -u "$arg" >/dev/null 2>&1 || die "no account called $arg."
  done
  if [ "$ONLY_CHECK" = 0 ]; then
    for pid in $(pgrep -x Dock); do
      [ "$(ps -o uid= -p "$pid" | tr -d ' ')" = "$(id -u)" ] || die "another account is still logged in. Restart, and log in to this one only."
    done
    for arg in BetterTouchTool iRightMouse; do
      ! pgrep -u "$(id -u)" -f "$arg[^/]*\\.app/Contents/MacOS/" >/dev/null 2>&1 || die "quit $arg first."
    done
  fi

  # Download everything before running any of it
  TMP=$(mktemp -d) || die "could not make a temporary folder."
  trap 'rm -rf "$TMP"' EXIT
  echo "Downloading..."
  for cmd in "$GET_LOGIN_LAYOUT" "$GET_USER_LAYOUTS" "$GET_BETTERDISPLAY" "$GET_DESKTOP_DOCK" "$GET_LOGIN_WALLPAPER" \
             "$GET_BETTERTOUCHTOOL" "$GET_IRIGHTMOUSE" "$GET_ZSHRC" "$GET_TERMINAL_THEME" "$GET_USER_TERMINALS"; do
    cmd=${cmd/$from/$to}
    (cd "$TMP" && $cmd) || die "this download failed, so nothing was changed: $cmd"
  done
  for f in "$TMP"/*.sh; do
    head -1 "$f" | grep -q '^#!/bin/bash' && bash -n "$f" || die "${f##*/} is not a valid script. Nothing was changed."
  done
  zsh -n "$TMP/new.zshrc" || die "the repo's .zshrc has a syntax error. Nothing was changed."
  PROFILE=$(/usr/libexec/PlistBuddy -c "Print :name" "$TMP/$THEME" 2>/dev/null)
  case "$PROFILE" in ""|*[\"\\]*) die "the theme has no usable profile name. Nothing was changed." ;; esac

  # Show what would change
  CHECKING=1
  layout_and_mouse --check
  title "Terminal, this account"
  if [ ! -e "$HOME/.zshrc" ]; then echo ".zshrc: none yet, would be added."
  elif cmp -s "$TMP/new.zshrc" "$HOME/.zshrc"; then echo ".zshrc: already matches the repo."
  else
    echo ".zshrc: would be replaced, with a backup. Lines only in yours:"
    lost=$(diff "$HOME/.zshrc" "$TMP/new.zshrc" | sed -n 's/^< /    /p' | grep '[^ ]')
    echo "${lost:-    none}"
  fi
  echo "Theme: \"$PROFILE\" would be the default profile."
  echo "Both would then be copied to the other accounts, replacing their .zshrc and Terminal settings."
  if [ "$ONLY_CHECK" = 1 ]; then echo; echo "Check only: nothing was changed."; exit 0; fi

  echo
  printf 'Apply all of this? Type yes to continue: '
  read -r answer </dev/tty || answer=""
  [ "$answer" = yes ] || { echo "Nothing was changed."; exit 0; }

  CHECKING=0
  layout_and_mouse
  title "Terminal, this account"
  if set_up_terminal; then
    SUMMARY+=("OK       Terminal, this account")
    step "Terminal, other accounts" "match-other-user-terminal-to-current.sh" "${NAMES[@]}"
  else
    echo "FAILED: $WHY."; problems=1
    SUMMARY+=("LOOK AT  Terminal, this account" "SKIPPED  Terminal, other accounts")
  fi

  title "Summary"
  printf '%s\n' "${SUMMARY[@]}"
  echo
  [ "$problems" = 0 ] || echo "Scroll up to the steps marked LOOK AT to see what happened."
  echo "Now choose Restart from the Apple menu. Don't use Log Out for this first one."
  exit "$problems"
}

main "$@"
