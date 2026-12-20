# shellcheck shell=bash
# Aliases for interactive shells, grouped by purpose and sorted by name within each group. Functions live in
# functions.sh. Fedora already defines colored ls and grep, ll, and l.; Debian and Ubuntu define colored ls and grep in
# the user's .bashrc, which this setup replaces, so ls and grep are defined here too, the same way. Their colors come
# from LS_COLORS, which .bashrc sets.
[[ $- == *i* ]] || return 0

# Shell
# History and command shortcuts
alias hist='history'
alias sudo='sudo ' # the trailing space makes the next word alias-expand too

# Listing
# adirs and ldirs print one name per line and leave out links to directories, which ls -p does not mark with a slash.
alias adirs="ls -Ap | sed -n 's,/\$,,p'" # directory names, hidden ones included
alias l='ls -lF --color=auto'            # long format, with type marks (/ * @)
alias l.='ls -d .* --color=auto'         # hidden entries
alias la='ls -laF --color=auto'          # long format, including dotfiles
alias ldirs="ls -p | sed -n 's,/\$,,p'"  # directory names
alias ll='ls -lAhF --color=auto'         # long format, including hidden files, human-readable sizes
alias llsd="ls -lF | grep '^d'"          # directories only, long format
alias llsf="ls -lF | grep '^-'"          # regular files only, long format
alias ls='ls --color=auto'               # color each kind of file
alias lsd='ls -ld --color=auto'          # the entries named, or else the current directory, long format
alias lsda='ls -ld .* --color=auto'      # hidden entries, long format
alias lsdir='ls -d */ --color=auto'      # directories, and links to them, that are not hidden
alias lsf='ls -d * --color=auto'         # entries that are not hidden, files and directories alike

# Directory navigation shortcuts
alias ..='cd ..'                          # go up one directory level
alias cd1='cd ..'                         # go up one directory level
alias ...='cd ../..'                      # go up two directory levels
alias cd2='cd ../..'                      # go up two directory levels
alias ....='cd ../../..'                  # go up three directory levels
alias cd3='cd ../../..'                   # go up three directory levels
alias .....='cd ../../../..'              # go up four directory levels
alias cd4='cd ../../../..'                # go up four directory levels
alias cd5='cd ../../../../..'             # go up five directory levels
alias cd6='cd ../../../../../..'          # go up six directory levels
alias cd7='cd ../../../../../../..'       # go up seven directory levels
alias cd8='cd ../../../../../../../..'    # go up eight directory levels
alias cd9='cd ../../../../../../../../..' # go up nine directory levels

# Network
# Short names for the functions in functions.sh
alias ips='allips'
alias locip='localip'
alias pubip='publicip'

# HTTP requests with libwww-perl, when it is installed: GET URL, POST URL, ...
if command -v lwp-request >/dev/null; then
    alias DELETE='lwp-request -m DELETE'
    alias GET='lwp-request -m GET'
    alias HEAD='lwp-request -m HEAD'
    alias OPTIONS='lwp-request -m OPTIONS'
    alias POST='lwp-request -m POST'
    alias PUT='lwp-request -m PUT'
    alias TRACE='lwp-request -m TRACE'
fi

# Tools
# Git, grep, tmux, and other tools
alias gitcm='git commit'                     # commit
alias githash='git rev-parse --short=8 HEAD' # short hash of the current commit
alias grep='grep --color=auto'               # highlight matches
alias gs='git status'                        # status; `command gs` runs Ghostscript
alias tmuxa='tmux attach -d -t'              # tmuxa SESSION: attach, detaching other clients
alias tree='tree -C'                         # color output, even when piped

# Editor shortcuts
if command -v vim >/dev/null; then
    alias vi='vim' # only when vim exists, so vi keeps working without it
fi

# Completion for the aliases of Git commands (see 00-completion.sh)
complete_alias gitcm gs
