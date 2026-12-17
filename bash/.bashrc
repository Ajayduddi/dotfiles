# shellcheck shell=bash
# Keep the distribution defaults and local Bash customizations.
if [[ -r /etc/bashrc ]]; then
    source /etc/bashrc
fi

export BUN_INSTALL="$HOME/.bun"
export DISABLE_TELEMETRY=1
export VISUAL=nano EDITOR=nano

if [[ -d /usr/lib/jvm/java-25-openjdk ]]; then
    export JAVA_HOME=/usr/lib/jvm/java-25-openjdk
elif [[ -z ${JAVA_HOME:-} && -d /usr/lib/jvm/java-openjdk ]]; then
    export JAVA_HOME=/usr/lib/jvm/java-openjdk
fi

if [[ -r "$HOME/.cargo/env" ]]; then
    source "$HOME/.cargo/env"
fi

# Reorder managed paths without duplicating them when starting a subshell.
_bash_prepend_path() {
    local entry=$1 rest=":$PATH:"
    while [[ $rest == *":$entry:"* ]]; do
        rest=${rest//":$entry:"/:}
    done
    rest=${rest#:}
    rest=${rest%:}
    PATH="$entry${rest:+:$rest}"
}
_bash_prepend_path "$HOME/bin"
_bash_prepend_path "$HOME/.local/bin"
if [[ -n ${JAVA_HOME:-} ]]; then _bash_prepend_path "$JAVA_HOME/bin"; fi
_bash_prepend_path "$BUN_INSTALL/bin"
_bash_prepend_path /usr/pgsql-17/bin
_bash_prepend_path "$HOME/.local/share/lerd/bin"
unset -f _bash_prepend_path
case ":$PATH:" in
    *":$HOME/go/bin:"*) ;;
    *) PATH="$PATH:$HOME/go/bin" ;;
esac
export PATH

for rc in "$HOME"/.bashrc.d/*; do
    if [[ -f $rc && -r $rc ]]; then source "$rc"; fi
done
unset rc

# Readline, prompts and aliases belong to interactive shells only.
[[ $- == *i* ]] || return 0

if [[ -n ${TMUX:-} ]]; then
    export STARSHIP_CONFIG="$HOME/.config/starship-tmux.toml"
else
    export STARSHIP_CONFIG="$HOME/.config/starship.toml"
fi
if command -v starship >/dev/null 2>&1; then
    eval "$(starship init bash)"
fi

if ! declare -F _init_completion >/dev/null && [[ -r /usr/share/bash-completion/bash_completion ]]; then
    source /usr/share/bash-completion/bash_completion
fi

# Keep NVM available without overriding Lerd's Node selection.
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
if [[ -s "$NVM_DIR/nvm.sh" ]] && ! declare -F nvm >/dev/null; then
    if [[ -x "$HOME/.local/share/lerd/bin/node" ]]; then
        source "$NVM_DIR/nvm.sh" --no-use
    else
        source "$NVM_DIR/nvm.sh"
    fi
    if [[ -s "$NVM_DIR/bash_completion" ]]; then source "$NVM_DIR/bash_completion"; fi
fi

# Load Bash completions on first Tab, then ask Readline to retry the command.
_dotfiles_completion() {
    local cmd=$1 script
    case $cmd in
        ng) script=$(SHELL=/bin/bash ng completion script 2>/dev/null) || return 1 ;;
        bun) script=$(bun completions bash 2>/dev/null) || return 1 ;;
        lerd) script=$(lerd completion bash 2>/dev/null) || return 1 ;;
        *) return 1 ;;
    esac
    [[ -n $script ]] || return 1
    source <(printf '%s\n' "$script") || return 1
    [[ $(complete -p "$cmd" 2>/dev/null) != *'_dotfiles_completion '* ]] || return 1
    return 124
}
for cmd in ng bun lerd; do
    if command -v "$cmd" >/dev/null && ! complete -p "$cmd" &>/dev/null; then
        complete -o default -F _dotfiles_completion "$cmd"
    fi
done
unset cmd

############################################
# Colors for ls (LS_COLORS)
# - Prefer vivid (8-bit palette) if available
# - Fallback to a rich static LS_COLORS mapping
############################################
if command -v dircolors >/dev/null 2>&1; then
  eval "$(dircolors -b)"
fi
if command -v vivid >/dev/null 2>&1; then
  LS_COLORS="$(vivid -m 8-bit generate molokai)"
  export LS_COLORS
else
  export LS_COLORS="${LS_COLORS:-}:no=00:fi=00:di=01;34:ln=01;36:ex=01;32:so=01;35:pi=01;33:bd=01;33:cd=01;33:su=01;41:sg=01;43:tw=01;34:ow=01;34:st=01;34:or=01;31:mi=01;31:\
*.sh=01;32:*.bash=01;32:*.zsh=01;32:*.py=01;32:*.rb=01;31:*.pl=01;33:*.js=01;33:*.ts=01;36:*.jsx=01;33:*.tsx=01;36:*.go=01;36:*.rs=01;33:*.c=01;36:*.h=36:*.cpp=01;36:*.hpp=36:*.java=01;33:*.kt=01;33:*.swift=01;33:\
*.md=01;35:*.txt=00;37:*.rst=00;37:*.org=00;37:\
*.json=36:*.yaml=36:*.yml=36:*.toml=36:*.ini=36:*.conf=36:\
*.jpg=01;33:*.jpeg=01;33:*.png=01;33:*.gif=01;33:*.bmp=01;33:*.tiff=01;33:*.svg=01;33:*.ico=01;33:*.webp=01;33:\
*.mp3=00;36:*.wav=00;36:*.flac=00;36:*.ogg=00;36:*.m4a=00;36:*.aac=00;36:*.opus=00;36:\
*.mp4=01;35:*.mkv=01;35:*.webm=01;35:*.avi=01;35:*.mov=01;35:*.wmv=01;35:*.flv=01;35:\
*.zip=01;31:*.tar=01;31:*.gz=01;31:*.bz2=01;31:*.xz=01;31:*.7z=01;31:*.rar=01;31:*.tgz=01;31:*.tbz=01;31:*.tbz2=01;31:*.txz=01;31:*.zst=01;31:\
*.pdf=01;31:*.doc=01;31:*.docx=01;31:*.xls=01;31:*.xlsx=01;31:*.ppt=01;31:*.pptx=01;31"
fi

# Colored ls defaults and helpers
alias ls='ls --color=auto'
alias ll='ls -lh --color=auto --group-directories-first'
alias la='ls -A --color=auto --group-directories-first'

# Quick legend for LS_COLORS
lscolor_legend() {
  local row
  local rows=(
    "01;34 [dir]        folder/"
    "01;36 [link]       link -> target"
    "01;32 [exec]       run.sh*"
    "01;31 [archive]    archive.zip"
    "01;33 [image]      image.png"
    "01;35 [video]      video.mkv"
    "00;36 [audio]      song.mp3"
    "36    [json]       config.json"
    "36    [yaml]       config.yaml"
    "01;35 [markdown]   README.md"
    "01;32 [python]     script.py"
    "01;33 [javascript] app.js"
    "01;36 [c/c++]      main.c"
  )
  echo "LS_COLORS legend (sample):"
  for row in "${rows[@]}"; do
    printf '\e[%sm%s\e[0m\n' "${row%% *}" "${row#* }"
  done
}

lscolor-legend() { lscolor_legend; }

# Use fd if available (faster than find)
if command -v fd >/dev/null 2>&1; then
    export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
    export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
else
    export FZF_DEFAULT_COMMAND='find . -type f'
fi

# Default fzf appearance & keybinds
export FZF_DEFAULT_OPTS="
    --height=40% --layout=reverse --border
    --ignore-case
    --info=inline
    --preview '[[ -f {} ]] && bat --style=numbers --color=always {} || ls -la {}'
    --preview-window=right:60%
    --bind 'ctrl-/:toggle-preview'
    --bind 'ctrl-u:page-up,ctrl-d:page-down'
    --bind 'ctrl-j:down,ctrl-k:up'
    --bind 'alt-j:half-page-down,alt-k:half-page-up'
    --color=bg+:#1e1e1e,bg:#121212,spinner:#ffcc00,hl:#00ffff
    --color=fg:#ffffff,header:#ff9900,info:#00ffff,pointer:#ff9900
    --color=marker:#ffcc00,fg+:#ffffff,prompt:#00ffcc,hl+:#ffcc00
"

# Reverse search (Ctrl+R)
export FZF_CTRL_R_OPTS="
    --preview 'echo {}' --preview-window=up:3:hidden:wrap
    --bind 'ctrl-/:toggle-preview'
"

# Prefer the installed fzf's own integration. Older packages ship separate files.
if command -v fzf >/dev/null; then
    if _fzf_init=$(fzf --bash 2>/dev/null) && [[ -n $_fzf_init ]]; then
        eval "$_fzf_init"
    elif [[ -r "$HOME/.fzf.bash" ]]; then
        source "$HOME/.fzf.bash"
    else
        for file in /usr/share/fzf/shell/{key-bindings,completion}.bash; do
            if [[ -r $file ]]; then source "$file"; fi
        done
        unset file
    fi
    unset _fzf_init
fi

# Ctrl+F picks directories for cd, files otherwise. Never evaluate typed input.
fzf_smart_widget() {
    local left=${READLINE_LINE:0:READLINE_POINT} suffix=${READLINE_LINE:READLINE_POINT}
    local base=${left##* } prefix dir=. kind=f pattern selected var
    prefix=${left%"$base"}
    case $base in
        \~|\~/*) base="$HOME${base:1}" ;;
        *)
            if [[ $base =~ ^\$([a-zA-Z_][a-zA-Z_0-9]*)(/.*)?$ ]]; then
                var=${BASH_REMATCH[1]}
                base="${!var:-}${BASH_REMATCH[2]}"
            fi ;;
    esac
    if [[ -d $base ]]; then
        dir=$base
        pattern=''
    elif [[ $base == */* ]]; then
        dir=${base%/*}
        dir=${dir:-/}
        pattern=${base##*/}
    else
        pattern=$base
    fi
    [[ -d $dir ]] || return 0
    [[ $dir == -* ]] && dir="./$dir"
    [[ ${left%% *} == cd ]] && kind=d
    selected=$(
        if command -v fd >/dev/null; then
            fd -i -t "$kind" --hidden --follow --exclude .git -- . "$dir"
        else
            find "$dir" -name .git -prune -o -type "$kind" -print
        fi 2>/dev/null | fzf --no-multi --query="$pattern" \
            --preview 'if [ -f {} ]; then bat --style=numbers --color=always -- {} 2>/dev/null || head -n 200 -- {}; else ls -la -- {}; fi'
    ) || return 0
    [[ -n $selected ]] || return 0
    printf -v selected '%q' "$selected"
    READLINE_LINE="$prefix$selected$suffix"
    READLINE_POINT=$(( ${#prefix} + ${#selected} ))
}
if command -v fzf >/dev/null; then
    bind -x '"\C-f": fzf_smart_widget'
fi

# Append new entries without importing other sessions' history.
HISTFILE="$HOME/.bash_history"
HISTSIZE=10000
HISTFILESIZE=10000
HISTCONTROL=ignoreboth:erasedups
HISTTIMEFORMAT='%F %T '
shopt -s histappend

############################################
# zoxide (smarter cd)
############################################
if command -v zoxide >/dev/null 2>&1 && ! declare -F __zoxide_hook >/dev/null; then
  eval "$(zoxide init --cmd cd bash)"
fi

############################################
# Aliases
############################################
alias rm='rm -i'
alias cp='cp -i'
alias mv='mv -i'
alias sudo='sudo '

############################################
# Secure Clear Function
############################################
secure_clear() {
    if [ -x /usr/bin/clear_console ]; then
        /usr/bin/clear_console -q
    else
        printf '\033c\e[3J'  # Full screen clear
    fi
}
alias sclear='secure_clear'
alias cl='secure_clear'

# Preserve prompt hooks installed by Starship and zoxide.
if (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 1) )); then
    if [[ "${PROMPT_COMMAND[*]:-}" != *'history -a'* ]]; then
        PROMPT_COMMAND+=('history -a')
    fi
elif [[ ${PROMPT_COMMAND:-} != *'history -a'* ]]; then
    PROMPT_COMMAND[0]="${PROMPT_COMMAND[0]:+${PROMPT_COMMAND[0]}; }history -a"
fi
