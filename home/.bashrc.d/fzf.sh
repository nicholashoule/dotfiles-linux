# shellcheck shell=bash
# fzf
# https://github.com/junegunn/fzf#key-bindings-for-command-line
# Turns on the shortcuts that come with fzf, which its packages leave off: Ctrl+R searches the history, Ctrl+T inserts
# files at the cursor, Alt+C changes to a directory below this one, and ** then Tab completes from a list, as in
# `vim **`. Set FZF_DEFAULT_OPTS in ~/.bashrc.d/local.sh to change how fzf looks, or give a key back to Bash there:
# bind '"\C-r": reverse-search-history'
# Each distribution keeps the files somewhere else, and reading them starts no fzf. Only where they are missing, as in
# Ubuntu's container images, which leave out /usr/share/doc, does `fzf --bash` print them; fzf before 0.48 cannot, and
# then Bash's own keys stay.
if [[ $- == *i* ]] && command -v fzf >/dev/null; then
    # Fedora, then Debian and Ubuntu.
    for fzf_script in /usr/share/fzf/shell/key-bindings.bash /usr/share/doc/fzf/examples/key-bindings.bash; do
        if [[ -r $fzf_script ]]; then
            # shellcheck source=/dev/null
            . "$fzf_script"
            break
        fi
    done
    if ! declare -F __fzf_history__ >/dev/null && fzf_script=$(fzf --bash 2>/dev/null); then
        eval "$fzf_script"
    fi
    # The ** completion: Fedora's, which bash-completion has usually loaded by now, then Debian's and Ubuntu's, newer
    # releases first.
    for fzf_script in /etc/bash_completion.d/fzf /usr/share/doc/fzf/examples/completion.bash \
        /usr/share/bash-completion/completions/fzf; do
        if declare -F _fzf_complete >/dev/null; then break; fi
        if [[ -r $fzf_script ]]; then
            # shellcheck source=/dev/null
            . "$fzf_script"
        fi
    done
    unset fzf_script
fi
