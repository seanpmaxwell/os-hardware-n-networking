# Custom Path export for homebrew where "brewadmin" is a shared homebrew account
# export PATH="/opt/homebrew/bin:$PATH"
# alias brew='sudo -H -u brewadmin /opt/homebrew/bin/brew'

# Use nano for Ctrl+X Ctrl+E and other programs that open an editor.
# export VISUAL=nano
# export EDITOR=nano

# Open the current command in $VISUAL with Ctrl+X Ctrl+E,
# then put the cursor at the end of the command.
# A multi-line command starts on a new line, same as pasting.
autoload -Uz edit-command-line
zle -N edit-command-line
edit-command-line-end() {
  zle edit-command-line
  [[ $BUFFER == *$'\n'* && $BUFFER != $'\n'* ]] && BUFFER=$'\n'$BUFFER
  CURSOR=${#BUFFER}
}
zle -N edit-command-line-end
bindkey '^X^E' edit-command-line-end

# Prompt and ls colors. The shades come from the Terminal profile
PROMPT='%B%F{2}%n@%m%f%b:%B%F{4}%~%f%b$ '
export CLICOLOR=1
export LSCOLORS=Exfxcxdxbxegedabagacad

# When copying and pasting a multi-line statement, this makes it start on a new line
paste-on-new-line() {
  local pasted
  zle .bracketed-paste pasted
  [[ -z $BUFFER && $pasted == *$'\n'* ]] && LBUFFER=$'\n'
  LBUFFER+=$pasted
}
zle -N bracketed-paste paste-on-new-line
if command -v fnm >/dev/null; then
  eval "$(fnm env --use-on-cd --shell zsh)"
fi
