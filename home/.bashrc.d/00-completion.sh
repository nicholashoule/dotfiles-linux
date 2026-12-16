# shellcheck shell=bash
# Completion helpers for the other snippets and local.sh; this file loads first.
# https://www.gnu.org/software/bash/manual/html_node/Programmable-Completion.html
[[ $- == *i* ]] || return 0

# complete_alias ALIAS...
# Completes each ALIAS as the command it stands for, such as gs as git status, which bash does not do itself. Define the
# alias first.
complete_alias() {
    [[ $# -gt 0 ]] || { printf 'usage: complete_alias ALIAS...\n' >&2; return 2; }
    complete -F __dotfiles_complete_alias -- "$@"
}

# lazy_completion COMMAND GENERATOR...
# Completes COMMAND with the script GENERATOR prints, such as `kubectl completion bash`, run on the first Tab after
# COMMAND instead of in every new shell. A completion already registered stays, and a completion file named after
# COMMAND, yours or a package's, wins over GENERATOR.
lazy_completion() {
    [[ $# -ge 2 ]] || { printf 'usage: lazy_completion COMMAND GENERATOR...\n' >&2; return 2; }
    ! complete -p -- "$1" &>/dev/null || return 0
    declare -gA __dotfiles_completions
    __dotfiles_completions[$1]=${*:2}
    complete -F __dotfiles_load_completion -- "$1"
}

# __dotfiles_complete_alias ALIAS
# Rewrites the command line with what ALIAS stands for, then completes it with that command's own completion, loading it
# first when needed (status 124).
__dotfiles_complete_alias() {
    local name=$1 spec rest try
    local -a expansion
    read -ra expansion <<<"${BASH_ALIASES[$name]-}"
    [[ ${#expansion[@]} -gt 0 && ${expansion[0]} != "$name" ]] || return 0
    spec=${expansion[*]}
    COMP_LINE=$spec${COMP_LINE#"$name"}
    COMP_POINT=$((COMP_POINT + ${#spec} - ${#name}))
    COMP_WORDS=("${expansion[@]}" "${COMP_WORDS[@]:1}")
    COMP_CWORD=$((COMP_CWORD + ${#expansion[@]} - 1))
    for try in 1 2 3; do
        spec=$(complete -p -- "${expansion[0]}" 2>/dev/null || complete -p -D 2>/dev/null)
        [[ $spec =~ \ -F\ ([^\ ]+) ]] || return 0
        rest=$spec
        spec=${BASH_REMATCH[1]}
        while [[ $rest =~ \ -o\ ([a-z]+)(.*) ]]; do
            compopt -o "${BASH_REMATCH[1]}" 2>/dev/null
            rest=${BASH_REMATCH[2]}
        done
        "$spec" "${expansion[0]}" "${COMP_WORDS[COMP_CWORD]}" "${COMP_WORDS[COMP_CWORD - 1]}"
        [[ $? -eq 124 && $try -lt 3 ]] || return 0
    done
}

# __dotfiles_load_completion COMMAND
# The stand-in lazy_completion registers: gives way to a completion file, which may need bash-completion, or else to the
# generated script, which runs only if its generator succeeded, and has bash complete the same line again (status 124).
__dotfiles_load_completion() {
    local name=${1##*/} script dir
    local -a generator dirs
    complete -r -- "$name" 2>/dev/null
    if [[ -n ${BASH_COMPLETION_VERSINFO-} ]]; then
        IFS=: read -ra dirs <<<"${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
        for dir in "${BASH_COMPLETION_USER_DIR-}" "${dirs[@]/%//bash-completion}"; do
            [[ -n $dir ]] || continue
            for script in "$dir/completions/$name" "$dir/completions/$name.bash" "$dir/completions/_$name"; do
                [[ -r $script ]] || continue
                # shellcheck source=/dev/null
                . "$script"
                return 124
            done
        done
    fi
    read -ra generator <<<"${__dotfiles_completions[$name]-}"
    if [[ ${#generator[@]} -gt 0 ]] && script=$("${generator[@]}" 2>/dev/null); then
        eval "$script"
    fi
    return 124
}
