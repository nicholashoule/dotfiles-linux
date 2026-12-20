#!/usr/bin/env bash
# Regression checks for the shell startup files and, optionally, the manager.
#
# Usage: bash tests/check.sh [MANAGER]
#
# Each shell check runs a startup file with bash in an empty environment (env -i) and a throwaway HOME, so nothing reads
# or changes your real home. Passing a built homeskillet binary as MANAGER also links, checks, and unlinks every file
# under home/ in a temporary home, and dry-runs the setup steps.
# Exit status: 0 when all checks pass, 1 when a check fails, 2 for usage errors.

# POSIX syntax until bash is confirmed, so `sh tests/check.sh` fails clearly.
if [ -z "${BASH_VERSION:-}" ]; then
    printf 'check.sh: run with bash: bash tests/check.sh\n' >&2
    exit 2
fi
set -euo pipefail
# CDPATH can redirect cd to another directory and make it print the path.
unset CDPATH

# Global variables
REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
readonly REPO
MANAGER=''
MANAGER_OUTPUT=''
SED_BIN=''
SNIPPETS=()
TEST_ROOT=''
LIST_HOME=''

# usage information
usage() {
    printf 'Usage: bash tests/check.sh [MANAGER]\n'
    printf 'Runs the shell regression checks; with a homeskillet binary as MANAGER,\n'
    printf 'also links, checks, and unlinks every file under home/ in a temporary home.\n'
}

# die prints an error message and exits with status 2.
die() {
    printf 'check.sh: %s\n' "$1" >&2
    exit 2
}

# pass prints a success message for the given test name.
pass() {
    printf 'ok   %s\n' "$1"
}

# skip reports a check that cannot run here, such as one needing an absent tool.
skip() {
    printf 'skip %s: %s\n' "$1" "$2"
}

# fail prints a failure message for the given test name and reason, then exits.
fail() {
    printf 'FAIL %s: %s\n' "$1" "$2" >&2
    exit 1
}

# cleanup removes the temporary test root directory if it exists.
cleanup() {
    if [[ -n $TEST_ROOT && -d $TEST_ROOT ]]; then
        rm -rf -- "$TEST_ROOT"
    fi
}

# setup prepares the environment for the tests, checking required commands, locating snippets, and creating a temporary
# test root.
setup() {
    local cmd
    for cmd in env find ls mktemp readlink sed; do
        command -v "$cmd" >/dev/null || die "missing required command: $cmd"
    done
    SED_BIN=$(command -v sed)
    # Git in the throwaway repositories ignores the user's and the system's config, so commit signing, hooks, and
    # templates set there never run or prompt here.
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

    SNIPPETS=("$REPO"/home/.bashrc.d/*)
    [[ -f ${SNIPPETS[0]} ]] || die "no snippets found in $REPO/home/.bashrc.d"

    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-check.XXXXXX")
}

# new_home prints a new empty directory to use as HOME.
new_home() {
    mktemp -d "$TEST_ROOT/home.XXXXXX"
}

# expect NAME EXPECTED HOME [VAR=value...] -- [ARG...] < script
# Runs the script on stdin with bash in an empty environment holding only HOME,
# PATH=/nonexistent, and any VAR=value given. It must exit zero and print exactly
# EXPECTED, stderr included, so stray warnings fail the check too.
expect() {
    local name=$1 expected=$2 home=$3 output status=0
    local -a vars=()
    shift 3
    while [[ $# -gt 0 && $1 != -- ]]; do
        vars+=("$1")
        shift
    done
    [[ ${1-} == -- ]] || die "expect: missing -- for '$name'"
    shift
    output=$(env -i HOME="$home" PATH=/nonexistent ${vars[@]+"${vars[@]}"} \
        "$BASH" --noprofile --norc -s -- "$@" 2>&1) || status=$?
    if [[ $status -ne 0 ]]; then
        fail "$name" "exit status $status: $output"
    elif [[ $output != "$expected" ]]; then
        fail "$name" "expected '$expected', got '$output'"
    fi
    pass "$name"
}

# manage HOME COMMAND [OPTION...]
# Runs a manager command for this repository against HOME and keeps its output in MANAGER_OUTPUT; a nonzero exit fails
# with that output.
manage() {
    local home=$1 command=$2 status=0
    shift 2
    MANAGER_OUTPUT=$("$MANAGER" "$command" --repo "$REPO" --home "$home" "$@" 2>&1) || status=$?
    if [[ $status -ne 0 ]]; then
        fail "homeskillet $command${*:+ $*}" "exit status $status: $MANAGER_OUTPUT"
    fi
}

# .bashrc prepends the user bins once, and its ~/.bashrc.d loop runs golang.sh, which appends the Go bin directory that
# the environment, or else the file `go env -w` writes, names. go runs only to turn telemetry off, once: the stub logs
# its arguments and saves the mode as Go does.
check_shell_path() {
    local home mode label log suffix
    for mode in absent default gopath gobin environment ignored relative telemetry; do
        home=$(new_home)
        mkdir -p "$home/.bashrc.d" "$home/.config/go/telemetry"
        ln -s "$REPO/home/.bashrc.d/golang.sh" "$home/.bashrc.d/golang.sh"
        printf 'off 2026-01-01' >"$home/.config/go/telemetry/mode"
        log=''
        case $mode in
            absent) label='go not installed' suffix='' ;;
            default) label='default GOPATH' suffix=":$home/go/bin" ;;
            gopath)
                label='GOPATH from go env -w' suffix=:/tools/go/bin
                printf 'GOPATH=/tools/go:/other/go\n' >"$home/.config/go/env"
                ;;
            gobin)
                label='GOBIN from go env -w' suffix=:/tools/bin
                printf 'GOPATH=/tools/go\nGOBIN=/tools/bin' >"$home/.config/go/env"
                ;;
            environment)
                label='GOBIN from the environment' suffix=:/preset/bin
                printf 'GOBIN=/tools/bin\n' >"$home/.config/go/env"
                ;;
            ignored)
                label='GOENV=off' suffix=":$home/go/bin"
                printf 'GOBIN=/tools/bin\n' >"$home/.config/go/env"
                ;;
            relative)
                label='relative GOBIN skipped' suffix=''
                printf 'GOBIN=relative/bin\n' >"$home/.config/go/env"
                ;;
            telemetry)
                label='Go telemetry switched off once' suffix=":$home/go/bin" log='[local go telemetry off]'
                printf 'local' >"$home/.config/go/telemetry/mode"
                ;;
        esac
        expect ".bashrc PATH, $label" "$home/.local/bin:$home/bin:/nonexistent$suffix$log" \
            "$home" -- "$mode" "$REPO/home/.bashrc" "$SED_BIN" <<'BASH'
case $1 in
    environment) GOBIN=/preset/bin ;;
    ignored) GOENV=off ;;
esac
if [[ $1 != absent ]]; then
    go() {
        printf '[%s go %s]' "$GOTOOLCHAIN" "$*" >>"$HOME/go.log"
        printf 'off 2026-01-01' >"$HOME/.config/go/telemetry/mode"
    }
fi
for attempt in 1 2; do
    source <("$3" -n '/^# User specific environment$/,$p' "$2")
done
printf '%s' "$PATH"
if [[ -e $HOME/go.log ]]; then printf '%s' "$(<"$HOME/go.log")"; fi
BASH
    done
}

# .bash_profile skips terminals whose gsettings schemas are missing, without writes. With Ptyxis and GNOME Terminal at
# their defaults, the first login sets the font and the copy and paste shortcuts (GNOME Terminal keeps its copy key),
# and a second login writes nothing. The gsettings stub prints each write as "schema key=value".
check_terminal_settings() {
    local home profile keys expected
    home=$(new_home)
    expect ".bash_profile terminals, schemas missing" '' "$home" \
        DBUS_SESSION_BUS_ADDRESS=test-session -- "$REPO/home/.bash_profile" <<'BASH'
gsettings() {
    if [[ $1 == set ]]; then printf 'unexpected write'; fi
    return 1
}
source "$1"
BASH

    profile=org.gnome.Terminal.Legacy.Profile
    keys=org.gnome.Terminal.Legacy.Keybindings
    # Without the font, each terminal keeps its own; the keys are set either way.
    expect ".bash_profile terminals, font missing" \
        "org.gnome.Ptyxis.Shortcuts copy-clipboard='<ctrl>c'" "$home" \
        DBUS_SESSION_BUS_ADDRESS=test-session -- "$REPO/home/.bash_profile" <<'BASH'
gsettings() {
    case "$1 $2 $3" in
        'get org.gnome.Ptyxis.Shortcuts copy-clipboard') printf "'<ctrl><shift>c'\n" ;;
        'get org.gnome.Ptyxis.Shortcuts paste-clipboard') printf "'<ctrl>v'\n" ;;
        get*) return 1 ;;
        set*) printf '%s %s=%s' "$2" "$3" "$4" ;;
    esac
}
source "$1"
BASH
    expected="org.gnome.Ptyxis use-system-font=false
org.gnome.Ptyxis font-name='MesloLGL Nerd Font 10'
org.gnome.Ptyxis.Shortcuts copy-clipboard='<ctrl>c'
org.gnome.Ptyxis.Shortcuts paste-clipboard='<ctrl>v'
$keys paste='<Control>v'
$profile use-system-font=false
$profile font='MesloLGL Nerd Font 10'
second login"
    expect ".bash_profile terminals, defaults" "$expected" "$home" \
        DBUS_SESSION_BUS_ADDRESS=test-session -- "$REPO/home/.bash_profile" <<'BASH'
uuid=b1dcc9dd-5262-4d8d-a863-c897e6d979b9
profile="org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:$uuid/"
keys=org.gnome.Terminal.Legacy.Keybindings:/org/gnome/terminal/legacy/keybindings/
declare -A settings=(
    ['org.gnome.Ptyxis use-system-font']=true
    ['org.gnome.Ptyxis font-name']="'Monospace 11'"
    ['org.gnome.Ptyxis.Shortcuts copy-clipboard']="'<ctrl><shift>c'"
    ['org.gnome.Ptyxis.Shortcuts paste-clipboard']="'<ctrl><shift>v'"
    ['org.gnome.Terminal.ProfilesList default']="'$uuid'"
    ["$profile use-system-font"]=true
    ["$profile font"]="'Monospace 12'"
    ["$keys copy"]="'<Control><Shift>c'"
    ["$keys paste"]="'<Control><Shift>v'"
)
gsettings() {
    [[ ${settings["$2 $3"]+set} ]] || return 1
    case $1 in
        get) printf '%s\n' "${settings["$2 $3"]}" ;;
        set) settings["$2 $3"]=$4 && printf '%s %s=%s\n' "${2%%:*}" "$3" "$4" ;;
        *) return 1 ;;
    esac
}
fc-list() { printf 'MesloLGL Nerd Font\n'; }
source "$1"
printf 'second login'
source "$1"
BASH
}

# stub_manager DIR MODE writes a stand-in homeskillet into DIR for the homeskillet.sh checks. Its completion command
# succeeds with a script that registers a completion (ok), or prints code that must never run and fails (fail), or is
# missing with an error, as in a homeskillet too old to have it (old).
stub_manager() {
    local dir=$1 mode=$2
    mkdir -p "$dir"
    case $mode in
        ok)
            cat >"$dir/homeskillet" <<'SH'
#!/bin/sh
[ "$1 $2" = 'completion bash' ] || exit 2
printf '%s\n' '_homeskillet() { :; }' 'complete -o filenames -F _homeskillet homeskillet'
SH
            ;;
        fail)
            cat >"$dir/homeskillet" <<'SH'
#!/bin/sh
printf '%s\n' 'printf evaluated'
exit 1
SH
            ;;
        old)
            cat >"$dir/homeskillet" <<'SH'
#!/bin/sh
echo 'homeskillet: unknown command "completion"' >&2
exit 1
SH
            ;;
    esac
    chmod +x "$dir/homeskillet"
}

# Every file in home/.local/share/bash-completion/completions, sourced alone, registers a completion for the command it
# is named after (less .bash) and prints nothing, and passes ShellCheck when it is installed. The directory holds no
# files until a shared completion is added, so the ShellCheck commands leave it to this check.
check_completion_files() {
    local home file name output
    home=$(new_home)
    for file in "$REPO"/home/.local/share/bash-completion/completions/*; do
        [[ -f $file ]] || continue
        name=${file##*/}
        name=${name%.bash}
        expect "completion file for $name" registered "$home" -- "$file" "$name" <<'BASH'
source "$1"
complete -p -- "$2" >/dev/null && printf registered
BASH
        if ! command -v shellcheck >/dev/null; then
            skip "completion file for $name, ShellCheck" "shellcheck is not installed"
            continue
        fi
        output=$(shellcheck -- "$file" 2>&1) || fail "completion file for $name, ShellCheck" "$output"
        pass "completion file for $name passes ShellCheck"
    done
}

# homeskillet.sh, through 00-completion.sh, registers a stand-in, starting nothing. The first completion loads the
# script homeskillet writes itself (homeskillet completion bash) only when that command succeeds: a failing command's
# output never runs, and a homeskillet too old to have the command, or none at all, leaves nothing registered and prints
# nothing. The stand-in returns 124, so bash completes the same line again. The interactive-only guards are removed,
# because the sandbox shell is not interactive; with them, such a shell loads nothing.
check_homeskillet_completion() {
    local home mode expected
    for mode in ok fail old none; do
        home=$(new_home)
        case $mode in
            ok) expected='stand-in|124|complete -o filenames -F _homeskillet homeskillet' ;;
            none) expected='' ;;
            *) expected='stand-in|124|' ;;
        esac
        if [[ $mode != none ]]; then
            stub_manager "$home/bin" "$mode"
        fi
        expect "homeskillet.sh completion, generator $mode" "$expected" "$home" PATH="$home/bin" -- \
            "$REPO/home/.bashrc.d" "$SED_BIN" <<'BASH'
for file in 00-completion homeskillet; do
    source <("$2" -e 's/\[\[ \$- == \*i\* \]\] && //' -e '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1/$file.sh")
done
[[ $(complete -p homeskillet 2>/dev/null) == 'complete -F __dotfiles_load_completion homeskillet' ]] || exit 0
printf 'stand-in|'
__dotfiles_load_completion homeskillet
printf '%s|' "$?"
complete -p homeskillet 2>/dev/null || :
BASH
    done
    home=$(new_home)
    stub_manager "$home/bin" ok
    expect "homeskillet.sh completion, non-interactive" '' "$home" PATH="$home/bin" -- \
        "$REPO/home/.bashrc.d" <<'BASH'
source "$1/00-completion.sh"
source "$1/homeskillet.sh"
complete -p homeskillet 2>/dev/null || :
BASH
}

# No snippet starts a tool to write its completion in a new interactive shell: kubectl, uv, and uvx are registered, and
# their stubs, which log every run, do not run until a completion asks.
check_lazy_completion() {
    local home tool
    home=$(new_home)
    mkdir "$home/bin"
    for tool in kubectl uv uvx; do
        cat >"$home/bin/$tool" <<'SH'
#!/bin/sh
name=${0##*/}
echo "$name $*" >>"$HOME/log"
echo "complete -W $name-word $name"
SH
        chmod +x "$home/bin/$tool"
    done
    expect "kubectl, uv, and uvx completion load on the first Tab" \
        "complete -W 'kubectl-word' kubectl|complete -W 'uv-word' uv|complete -W 'uvx-word' uvx|kubectl completion bash|uv generate-shell-completion bash|uvx --generate-shell-completion bash|" \
        "$home" PATH="$home/bin:/usr/bin:/bin" -- "$REPO/home/.bashrc.d" <<'BASH'
for file in 00-completion kubectl python; do
    source <(sed -e 's/\[\[ \$- == \*i\* \]\] && //' -e '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1/$file.sh")
done
if [[ -e $HOME/log ]]; then printf 'ran at startup|'; fi
for tool in kubectl uv uvx; do
    # A command typed by its path completes too.
    __dotfiles_load_completion "$HOME/bin/$tool"
    printf '%s|' "$(complete -p "$tool")" | sed "s/-W \([a-z-]*\) /-W '\1' /"
done
while IFS= read -r line; do printf '%s|' "$line"; done <"$HOME/log"
BASH
}

# lazy_completion gives way to a completion already registered and to a completion
# file named after the command, and complete_alias completes an alias with what it stands for: its words, options, and a
# completion that first loads itself (124).
check_completion_choices() {
    local home
    home=$(new_home)
    mkdir -p "$home/.local/share/bash-completion/completions"
    printf 'complete -W from-file tool\n' >"$home/.local/share/bash-completion/completions/tool"
    expect "lazy_completion keeps completions already there" \
        "complete -W mine mine|124 complete -W from-file tool|usage: lazy_completion COMMAND GENERATOR... (2)" "$home" \
        BASH_COMPLETION_VERSINFO=2 -- "$REPO/home/.bashrc.d/00-completion.sh" "$SED_BIN" <<'BASH'
source <("$2" -e '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
complete -W mine mine
lazy_completion mine generator
complete -p mine | { IFS= read -r line; printf "%s|" "${line//\'/}"; }
generator() { printf 'complete -W generated tool\n'; }
lazy_completion tool generator
__dotfiles_load_completion tool
printf '%s ' "$?"
complete -p tool | { IFS= read -r line; printf "%s|" "${line//\'/}"; }
message=$(lazy_completion tool 2>&1)
printf '%s (%s)' "$message" "$?"
BASH
    expect "complete_alias completes what the alias stands for" \
        'tool status --sh|2|tool status --sh|16|--short|' "$home" -- "$REPO/home/.bashrc.d/00-completion.sh" "$SED_BIN" <<'BASH'
source <("$2" -e '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
alias ts='tool status'
complete_alias ts
load() { complete -F _tool tool; return 124; }
_tool() {
    printf '%s|%s|%s|%s|' "${COMP_WORDS[*]}" "$COMP_CWORD" "$COMP_LINE" "$COMP_POINT"
    COMPREPLY=(--short)
}
complete -F load tool
COMP_WORDS=(ts --sh) COMP_CWORD=1 COMP_LINE='ts --sh' COMP_POINT=7
__dotfiles_complete_alias ts --sh ts
printf '%s|' "${COMPREPLY[@]}"
BASH
}

# With bash-completion installed, an interactive .bashrc loads it, and it loads a completion from the user directory on
# first use: here a throwaway mytool.bash. An empty compatibility directory keeps out the system's extra completion
# files, so the default handler is bash-completion's own.
check_completion_loading() {
    local home dir
    if [[ ! -r /usr/share/bash-completion/bash_completion && ! -r /etc/bash_completion ]]; then
        skip "bash-completion loading" "bash-completion is not installed"
        return
    fi
    home=$(new_home)
    dir="$home/.local/share/bash-completion/completions"
    mkdir -p "$dir" "$home/compat"
    printf '%s\n' '_mytool() { :; }' 'complete -o filenames -F _mytool mytool' >"$dir/mytool.bash"
    expect "bash-completion loads a user completion on first use" \
        'loaded|124|complete -o filenames -F _mytool mytool' "$home" \
        PATH="/usr/bin:/bin" BASH_COMPLETION_COMPAT_DIR="$home/compat" -- "$REPO/home/.bashrc" "$SED_BIN" <<'BASH'
source <("$2" -n -e 's/\$- == \*i\* && //' -e '/^# User specific environment$/,$p' "$1")
if [[ -n ${BASH_COMPLETION_VERSINFO-} ]]; then printf 'loaded|'; fi
complete -p mytool 2>/dev/null
loader=$(complete -p -D)
loader=${loader#*-F }
"${loader%% *}" mytool '' mytool
printf '%s|' "$?"
complete -p mytool
BASH
}

# .inputrc loads without a readline error, with the distribution's /etc/inputrc where there is one, and turns on the
# completion list settings (readline 8.1 or later). An ~/.inputrc.local in HOME loads last and wins. Loading it into a
# non-interactive shell needs emacs mode, without which bind only warns.
check_inputrc() {
    local home
    home=$(new_home)
    expect ".inputrc settings" \
        'set colored-completion-prefix on|set colored-stats on|set completion-ignore-case on|set mark-symlinked-directories on|set show-all-if-ambiguous on|set visible-stats on|' \
        "$home" -- "$REPO/home/.inputrc" <<'BASH'
set -o emacs
bind -f "$1"
while IFS= read -r line; do
    case $line in
        'set colored-'* | 'set completion-ignore-case '* | 'set mark-symlinked-'* | 'set show-all-if-ambiguous '* | \
            'set visible-stats '*) printf '%s|' "$line" ;;
    esac
done < <(bind -v)
BASH
    printf 'set visible-stats off\n' >"$home/.inputrc.local"
    expect ".inputrc loads ~/.inputrc.local last" 'set visible-stats off' "$home" -- "$REPO/home/.inputrc" <<'BASH'
set -o emacs
bind -f "$1"
while IFS= read -r line; do
    case $line in 'set visible-stats '*) printf '%s' "$line" ;; esac
done < <(bind -v)
BASH
}

# .bashrc sets LS_COLORS from dircolors in an interactive shell when nothing set it, from ~/.dircolors when that exists,
# and exports it; it keeps a value the distribution set, and leaves LS_COLORS unset without dircolors and in
# non-interactive shells. Only that block of .bashrc runs, its interactive-only test replaced, with a stand-in dircolors
# that prints which file it read.
check_ls_colors() {
    local home stub
    home=$(new_home)
    stub="$TEST_ROOT/dircolors"
    mkdir -p "$stub"
    cat >"$stub/dircolors" <<'STUB'
#!/bin/sh
if [ -n "${2-}" ]; then echo "LS_COLORS='di=01;36:'; export LS_COLORS"; else echo "LS_COLORS='di=01;34:'; export LS_COLORS"; fi
STUB
    chmod +x "$stub/dircolors"
    expect ".bashrc ls colors" "di=01;34:|exported|di=01;36:|di=01;35|unset|unset" \
        "$home" PATH="$stub" -- "$REPO/home/.bashrc" "$SED_BIN" <<'BASH'
rc=$1 sed=$2
block() { "$sed" -n -e '/^# Colors for ls, grep, and completion lists$/,/^fi$/p' "$rc"; }
interactive() { source <(block | "$sed" 's/\$- == \*i\*/i == i/'); }
interactive
printf '%s|' "$LS_COLORS"
if [[ $(declare -p LS_COLORS) == 'declare -x '* ]]; then printf 'exported|'; fi
unset LS_COLORS
: >"$HOME/.dircolors"
interactive
printf '%s|' "$LS_COLORS"
LS_COLORS='di=01;35'
interactive
printf '%s|' "$LS_COLORS"
unset LS_COLORS
PATH=/nonexistent interactive
printf '%s|' "${LS_COLORS-unset}"
source <(block)
printf '%s' "${LS_COLORS-unset}"
BASH
}

# .bashrc appends the completion colors to LS_COLORS once, however often it runs, after the distribution's entries so
# they win, sets just these when LS_COLORS is unset, keeps LS_COLORS's export state, and leaves non-interactive shells
# alone. Only that block of .bashrc runs, its interactive-only test replaced.
check_completion_colors() {
    local home colors
    home=$(new_home)
    colors='mi=00;33:*.readline-colored-completion-prefix=01;35'
    expect ".bashrc completion colors" "di=01;34:mi=01;37;41:$colors|exported|$colors|unexported|di=01;34" \
        "$home" -- "$REPO/home/.bashrc" "$SED_BIN" <<'BASH'
rc=$1 sed=$2
block() { "$sed" -n -e '/^# Completion list colors$/,/^fi$/p' "$rc"; }
interactive() { source <(block | "$sed" 's/\[\[ \$- == \*i\* \]\]/true/'); }
export LS_COLORS='di=01;34:mi=01;37;41:'
interactive
interactive
printf '%s|' "$LS_COLORS"
if [[ $(declare -p LS_COLORS) == 'declare -x '* ]]; then printf 'exported|'; fi
unset LS_COLORS
interactive
printf '%s|' "$LS_COLORS"
if [[ $(declare -p LS_COLORS) != 'declare -x '* ]]; then printf 'unexported|'; fi
LS_COLORS='di=01;34'
source <(block)
printf '%s' "$LS_COLORS"
BASH
}

# Every ~/.bashrc.d snippet is silent and leaves PATH alone when its tool is missing.
check_snippets_without_tools() {
    local home rc
    home=$(new_home)
    for rc in "${SNIPPETS[@]}"; do
        expect "${rc##*/}, tool missing" /nonexistent "$home" -- "$rc" <<'BASH'
source "$1"
printf '%s' "$PATH"
BASH
    done
}

# fzf.sh loads fzf's keys and ** completion from where each distribution keeps them, without running fzf, and only where
# the keys are missing from `fzf --bash`. An fzf too old for that changes nothing and prints nothing, what a failed run
# printed is never evaluated, and a shell that is not interactive loads nothing. Copies of fzf.sh without the
# interactive-only test, and without hiding fzf's errors, look for the files in a home with stand-ins, which print what
# they load.
check_fzf() {
    local home layout files file name expected
    for layout in \
        'Fedora|keys completion |usr/share/fzf/shell/key-bindings.bash etc/bash_completion.d/fzf' \
        'Debian and Ubuntu|keys completion |usr/share/doc/fzf/examples/key-bindings.bash usr/share/doc/fzf/examples/completion.bash' \
        'older Debian and Ubuntu|keys completion |usr/share/doc/fzf/examples/key-bindings.bash usr/share/bash-completion/completions/fzf' \
        'no files|ran fzf --bash: keys completion |' \
        'old fzf, no keys file|ran fzf --bash: completion |usr/share/bash-completion/completions/fzf'; do
        IFS='|' read -r name expected files <<<"$layout"
        home=$(new_home)
        "$SED_BIN" -e 's/\[\[ \$- == \*i\* \]\] && //' -e "s,/usr/share/,$home/usr/share/,g" -e "s,/etc/,$home/etc/,g" \
            -e 's, 2>/dev/null,,' "$REPO/home/.bashrc.d/fzf.sh" >"$home/fzf.sh"
        for file in $files; do
            mkdir -p "$home/${file%/*}"
            case $file in
                *key-bindings.bash) printf '%s\n' '__fzf_history__() { :; }' 'printf "keys "' ;;
                *) printf '%s\n' '_fzf_complete() { :; }' 'printf "completion "' ;;
            esac >"$home/$file"
        done
        expect "fzf.sh, $name" "$expected|" "$home" OLD="${name%%,*}" -- "$home/fzf.sh" <<'BASH'
fzf() {
    printf 'ran fzf %s: ' "$*" >&2
    if [[ $OLD == 'old fzf' ]]; then
        printf 'printf "evaluated a failed run"\n'
        return 2
    fi
    printf '%s\n' '__fzf_history__() { :; }' '_fzf_complete() { :; }' 'printf "keys completion "'
}
source "$1"
printf '%s' "${fzf_script-}|"
BASH
    done
    expect "fzf.sh, not interactive" '' "$(new_home)" -- "$REPO/home/.bashrc.d/fzf.sh" <<'BASH'
fzf() { printf 'ran fzf'; }
source "$1"
BASH
}

# The fzf installed here, when there is one, gets its keys and ** completion from fzf.sh in an interactive shell, and
# local.sh, which loads later, can give a key back to Bash.
check_fzf_keys() {
    local home output
    if [[ ! -x /usr/bin/fzf ]]; then
        skip "fzf's keys" "fzf is not installed"
        return
    fi
    if [[ ! -r /usr/share/fzf/shell/key-bindings.bash && ! -r /usr/share/doc/fzf/examples/key-bindings.bash ]] &&
        ! /usr/bin/fzf --bash >/dev/null 2>&1; then
        skip "fzf's keys" "this fzf is too old for fzf --bash, and its package's files are missing"
        return
    fi
    home=$(new_home)
    printf '. %q\n' "$REPO/home/.bashrc.d/fzf.sh" >"$home/.bashrc"
    cat >"$home/typed" <<'BASH'
[[ $(bind -X) == *__fzf_history__* && $(bind -X) == *fzf-file-widget* ]] && printf 'Ctrl+R, Ctrl+T, '
[[ $(bind -s) == *__fzf_cd__* ]] && printf 'Alt+C, '
declare -F _fzf_complete >/dev/null && printf '** | '
bind '"\C-r": reverse-search-history'
[[ $(bind -q reverse-search-history) == *'"\C-r"'* ]] && printf 'Ctrl+R given back\n'
BASH
    output=$(env -i HOME="$home" PATH=/usr/bin:/bin TERM=dumb "$BASH" -i "$home/typed" 2>/dev/null) || true
    [[ $output == 'Ctrl+R, Ctrl+T, Alt+C, ** | Ctrl+R given back' ]] || fail "fzf's keys" "got '$output'"
    pass "fzf.sh turns on the keys of the fzf installed here, and a key can go back to Bash"
}

# aws.sh leaves the region to the user's profile, and when either region variable is set, gives the other its value.
check_aws_region() {
    local home preset expected
    home=$(new_home)
    for preset in '' AWS_REGION=eu-west-1 AWS_DEFAULT_REGION=eu-west-1; do
        expected='unset unset'
        if [[ -n $preset ]]; then
            expected='eu-west-1 eu-west-1'
        fi
        expect "aws.sh region, ${preset:-nothing preset}" "$expected" "$home" \
            ${preset:+"$preset"} -- "$REPO/home/.bashrc.d/aws.sh" <<'BASH'
source "$1"
printf '%s %s' "${AWS_REGION-unset}" "${AWS_DEFAULT_REGION-unset}"
BASH
    done
}

# Telemetry opt-outs from .bashrc, gcp.sh, terraform.sh, and dotnet.sh are on by default, and values already in the
# environment win.
check_telemetry_defaults() {
    local home scenario expected
    local -a vars
    home=$(new_home)
    for scenario in defaults presets; do
        vars=()
        expected='1 true true 1 1'
        if [[ $scenario == presets ]]; then
            vars=(DO_NOT_TRACK=0 CLOUDSDK_SURVEY_DISABLE_PROMPTS=false
                CLOUDSDK_CORE_DISABLE_USAGE_REPORTING=false CHECKPOINT_DISABLE=0
                DOTNET_CLI_TELEMETRY_OPTOUT=0)
            expected='0 false false 0 0'
        fi
        expect "telemetry opt-outs, $scenario" "$expected" "$home" ${vars[@]+"${vars[@]}"} \
            -- "$REPO/home" "$SED_BIN" <<'BASH'
source <("$2" -n '/^# User specific environment$/,$p' "$1/.bashrc")
for rc in gcp terraform dotnet; do
    source "$1/.bashrc.d/$rc.sh"
done
printf '%s %s %s %s %s' "$DO_NOT_TRACK" "$CLOUDSDK_SURVEY_DISABLE_PROMPTS" \
    "$CLOUDSDK_CORE_DISABLE_USAGE_REPORTING" "$CHECKPOINT_DISABLE" "$DOTNET_CLI_TELEMETRY_OPTOUT"
BASH
    done
}

# functions.sh helpers work without external tools where they can, and report incorrect use (status 2) or a missing tool
# (status 127) clearly. Its interactive-only guard is removed, because the sandbox shell is not interactive.
check_functions() {
    local home output file
    home=$(new_home)
    expect "functions.sh helpers" \
        'a+b%26c%2F%C3%A9~_.-%2B%25|/a|/b c|usage: hgrep PATTERN (2)|publicip: curl is not installed (127)' \
        "$home" -- "$REPO/home/.bashrc.d/functions.sh" "$SED_BIN" <<'BASH'
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
printf '%s|' "$(urlencode 'a b&c/é~_.-+%')"
PATH='/a:/b c' paths | { read -r first; read -r second; printf '%s|%s|' "$first" "$second"; }
message=$(hgrep 2>&1)
printf '%s (%s)|' "$message" "$?"
message=$(publicip 2>&1)
printf '%s (%s)' "$message" "$?"
BASH
    # reload replaces the shell with BASH, here a stub that says it ran, with what, and where, and a login shell with a
    # login shell; "returned" after that would mean the shell was not replaced. It first saves the line to the history
    # archive. The job is a read that waits on a pipe, running and then stopped, and ends once it gets a line, since Bash
    # can report a job that a signal ends; a finished job, which Bash lists until it reports it, does not count. Aliases
    # of the same names do not stop the file from being read to its end.
    mkdir -p "$home/start"
    cat >"$home/stub-bash" <<'STUB'
#!/bin/sh
printf 'stub ran%s in %s' "${1:+ $1}" "${PWD##*/}"
STUB
    chmod +x "$home/stub-bash"
    expect "reload" \
        "function|usage: reload (2)|running: refused (1)|stopped: refused (1)|saved, stub ran in start|saved, stub ran -l in start" \
        "$home" -- "$REPO/home/.bashrc.d/functions.sh" "$SED_BIN" "$home/stub-bash" <<'BASH'
shopt -s expand_aliases
alias cddl='echo old' cdl='echo old' reload='echo old'
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
unalias cddl cdl reload
printf '%s|' "$(type -t truecolor)"
__dotfiles_history_save() { printf 'saved, '; }
cd "$HOME/start"
message=$(reload now 2>&1)
printf '%s (%s)|' "$message" "$?"
refusal='reload: this shell has jobs; finish them first (jobs lists them)'
set -m
exec 9<> <(:)
read -r -t 60 <&9 &
message=$(reload 2>&1)
printf 'running: %s (%s)|' "${message/"$refusal"/refused}" "$?"
kill -STOP %1
for ((i = 0; i < 100000; i++)); do [[ -z $(jobs -sp) ]] || break; done
message=$(reload 2>&1)
printf 'stopped: %s (%s)|' "${message/"$refusal"/refused}" "$?"
kill -CONT %1
echo >&9
wait
set +m
: &
until [[ -z $(jobs -rp) ]]; do :; done
BASH=$3
printf '%s|' "$(reload; printf ' and returned')"
shopt() { [[ $* == '-q login_shell' ]]; }
printf '%s' "$(reload; printf ' and returned')"
BASH
    # An interactive shell, without a terminal, reads these lines; its new shell reads the ones after reload. They come
    # through a pipe, which bash reads only as far as it needs.
    printf '. %q\n' "$REPO/home/.bashrc.d/functions.sh" "$REPO/home/.bashrc.d/history.sh" >"$home/.bashrc"
    cat >"$home/typed" <<'BASH'
cd "$HOME/start"
echo before
reload
printf 'after in %s' "${PWD##*/}"
BASH
    output=$(env -i HOME="$home" PATH=/usr/bin:/bin "$BASH" -i 2>/dev/null < <(cat "$home/typed")) || fail "reload, history" "$output"
    [[ $output == $'before\nafter in start' ]] || fail "reload, history" "printed '$output'"
    for file in "$home/.bash_history" "$home/.local/state/bash/history"; do
        [[ $(grep -cxE 'echo before|reload' "$file") -eq 2 ]] || fail "reload, history" "$file holds: $(<"$file")"
    done
    pass "reload keeps the directory, and the history and its archive up to its own line"
}

# check_cd_shortcuts checks that cdl lists the directory it changes to, and nothing when cd fails, and that cddl goes to
# the Downloads folder a stub xdg-user-dir names, or to ~/Downloads when that names the home directory, with or without
# a slash, or is missing, and cdt to the Desktop in the same way. A handler for missing commands, like Fedora's, must
# not be asked about xdg-user-dir.
check_cd_shortcuts() {
    local home
    home=$(new_home)
    mkdir -p "$home/bin" "$home/core" "$home/list/sub" "$home/Downloads" "$home/Telechargements" "$home/Desktop" \
        "$home/Bureau"
    ln -s "$(command -v ls)" "$home/core/ls"
    expect "cdl" 'sub|list|1 list|usage: cdl [DIRECTORY] (2)' "$home" PATH="$home/core" -- \
        "$REPO/home/.bashrc.d/functions.sh" "$SED_BIN" <<'BASH'
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
printf '%s|' "$(cdl "$HOME/list")"
cdl "$HOME/list" >/dev/null
printf '%s|' "${PWD##*/}"
cdl "$HOME/none" 2>/dev/null
printf '%s %s|' "$?" "${PWD##*/}"
message=$(cdl a b 2>&1)
printf '%s (%s)' "$message" "$?"
BASH
    cat >"$home/bin/xdg-user-dir" <<'STUB'
#!/bin/sh
case $1 in
    DOWNLOAD) echo "$FOUND" ;;
    DESKTOP) echo "$FOUND_DESKTOP" ;;
esac
STUB
    chmod +x "$home/bin/xdg-user-dir"
    expect "cddl" 'Telechargements|Downloads|Downloads|Downloads|usage: cddl (2)' "$home" PATH="$home/bin:$home/core" -- \
        "$REPO/home/.bashrc.d/functions.sh" "$SED_BIN" "$home/core" <<'BASH'
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
command_not_found_handle() { printf 'asked about %s' "$1"; }
for FOUND in "$HOME/Telechargements" "$HOME" "$HOME/"; do
    export FOUND
    cddl
    printf '%s|' "${PWD##*/}"
done
cd "$HOME"
PATH=$3
cddl
printf '%s|' "${PWD##*/}"
message=$(cddl x 2>&1)
printf '%s (%s)' "$message" "$?"
BASH
    expect "cdt" 'Bureau|Desktop|Desktop|usage: cdt (2)' "$home" PATH="$home/bin:$home/core" -- \
        "$REPO/home/.bashrc.d/functions.sh" "$SED_BIN" "$home/core" <<'BASH'
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
for FOUND_DESKTOP in "$HOME/Bureau" "$HOME"; do
    export FOUND_DESKTOP
    cdt
    printf '%s|' "${PWD##*/}"
done
cd "$HOME"
PATH=$3
cdt
printf '%s|' "${PWD##*/}"
message=$(cdt x 2>&1)
printf '%s (%s)' "$message" "$?"
BASH
}

# check_aliases runs each listing alias in a directory holding a file, a directory, a hidden directory, and a link to a
# directory, and compares the names it lists. It runs the short names of the network functions against stand-ins, and the
# libwww-perl ones against a stub lwp-request, without which they must not exist.
check_aliases() {
    local home tool
    home=$(new_home)
    mkdir -p "$home/bin" "$home/core" "$home/list/dir" "$home/list/.hidden"
    printf '%2048s' '' >"$home/list/file"
    ln -s dir "$home/list/link"
    for tool in grep ls sed; do
        ln -s "$(command -v "$tool")" "$home/core/$tool"
    done
    cat >"$home/bin/lwp-request" <<'STUB'
#!/bin/sh
printf '%s ' "$*"
STUB
    chmod +x "$home/bin/lwp-request"
    expect "listing aliases" \
        'adirs .hidden dir|l dir/ file link|l. .hidden|la .hidden/ dir/ file link|ldirs dir|ll .hidden/ dir/ file link|llsd dir/|llsf file|ls dir file link|lsd dir file|lsda .hidden|lsdir dir/ link/|lsf dir file link|2.0K|lsd itself' \
        "$home" PATH="$home/core" -- "$REPO/home/.bashrc.d/aliases.sh" "$SED_BIN" <<'BASH'
shopt -s expand_aliases
complete_alias() { :; }
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
cd "$HOME/list"
# names NAME prints NAME and the name at the end of each line on stdin, except the directory itself and its parent, which
# Bash before 5.2 includes in .*
names() {
    local line list=$1
    while IFS= read -r line; do
        line=${line%% -> *}
        case ${line##* } in
            . | .. | ./ | ../) ;;
            *) [[ $line == 'total '* ]] || list+=" ${line##* }" ;;
        esac
    done
    printf '%s|' "$list"
}
adirs | names adirs
l | names l
l. | names l.
la | names la
ldirs | names ldirs
ll | names ll
llsd | names llsd
llsf | names llsf
ls | names ls
lsd dir file | names lsd
lsda | names lsda
lsdir | names lsdir
lsf | names lsf
[[ $(ll) == *' 2.0K '* ]] && printf '2.0K|'
[[ $(lsd) == d*' .' ]] && printf 'lsd itself'
BASH
    expect "network aliases" \
        'allips localip publicip none|-m DELETE x -m GET x -m HEAD x -m OPTIONS x -m POST x -m PUT x -m TRACE x ' \
        "$home" PATH="$home/core" -- "$REPO/home/.bashrc.d/aliases.sh" "$SED_BIN" "$home/bin" <<'BASH'
shopt -s expand_aliases
complete_alias() { :; }
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
allips() { printf 'allips '; }
localip() { printf 'localip '; }
publicip() { printf 'publicip '; }
ips
locip
pubip
alias DELETE GET HEAD OPTIONS POST PUT TRACE >/dev/null 2>&1 || printf 'none|'
PATH=$3
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
DELETE x
GET x
HEAD x
OPTIONS x
POST x
PUT x
TRACE x
BASH
}

# run_secret_scan HOME REPO MODE prints the output of scripts/check-secrets.sh run in REPO with HOME, ignoring the real
# global Git config, and returns its status.
run_secret_scan() {
    (cd "$2" && env -i HOME="$1" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
        "$BASH" "$REPO/scripts/check-secrets.sh" "$3" 2>&1)
}

# scripts/check-secrets.sh passes clean content; blocks secrets without printing them, force-added ignored files, and
# personal details; honors the allow marker and !exceptions; and checks committed files with --all. The fake secrets are
# assembled at run time, so this file never contains one.
check_secret_scan() {
    local home repo output status aws aws_secret github key expected
    if ! command -v git >/dev/null; then
        skip "secret scan" "git is not installed"
        return
    fi
    home=$(new_home)
    repo="$home/repo"
    aws="AKIA""$(printf 'Q%.0s' {1..16})"
    aws_secret="$(printf 'k%.0s' {1..40})"
    github="ghp_""$(printf 'a%.0s' {1..36})"
    key="-----BEGIN OPENSSH ""PRIVATE KEY-----"
    git init -q "$repo"
    cp "$REPO/.gitignore" "$repo/.gitignore"
    git -C "$repo" config user.email 'tester@example.invalid'
    git -C "$repo" config user.name 'Tester'

    printf 'hello\n' >"$repo/notes.txt"
    git -C "$repo" add .gitignore notes.txt
    status=0
    output=$(run_secret_scan "$home" "$repo" --staged) || status=$?
    [[ $status -eq 0 && -z $output ]] || fail "secret scan, clean" "exit status $status: $output"
    pass "secret scan, clean content passes"

    printf 'id=%s\ntoken=%s\n%s\nallowed=%s # secret-scan: allow\nexport AWS_SECRET_ACCESS_KEY=%s\n' \
        "$aws" "$github" "$key" "$github" "$aws_secret" >"$repo/config.txt"
    mkdir -p "$repo/home/.aws"
    printf '[default]\n' >"$repo/home/.aws/credentials"
    printf 'path=%s/x\nemail=tester@example.invalid\n' "$home" >"$repo/personal.txt"
    git -C "$repo" add config.txt personal.txt
    git -C "$repo" add -f home/.aws/credentials
    status=0
    output=$(run_secret_scan "$home" "$repo" --staged) || status=$?
    [[ $status -eq 1 ]] || fail "secret scan, findings" "exit status $status: $output"
    for expected in 'config.txt:1: AWS access key ID' 'config.txt:2: GitHub token' \
        'config.txt:3: private key' 'config.txt:5: AWS secret access key' \
        'home/.aws/credentials: ignored by .gitignore' 'personal.txt:1: home directory path' \
        'personal.txt:2: Git user email' '7 finding(s)'; do
        [[ $output == *"$expected"* ]] || fail "secret scan, findings" "missing '$expected' in: $output"
    done
    [[ $output != *"$aws"* && $output != *"$github"* && $output != *"$aws_secret"* ]] ||
        fail "secret scan, findings" "the output prints a secret"
    pass "secret scan blocks secrets, ignored files, and personal details unprinted"

    git -C "$repo" commit -q -m test
    status=0
    output=$(run_secret_scan "$home" "$repo" --all) || status=$?
    [[ $status -eq 1 && $output == *'config.txt:1: AWS access key ID'* ]] ||
        fail "secret scan, --all" "exit status $status: $output"
    pass "secret scan --all checks committed files"

    printf 'save-exact=true\n' >"$repo/home/.npmrc"
    git -C "$repo" add -f home/.npmrc
    output=$(run_secret_scan "$home" "$repo" --staged) || true
    [[ $output == *'home/.npmrc: ignored by'* ]] || fail "secret scan, exception" "not blocked: $output"
    printf '!home/.npmrc\n' >>"$repo/.gitignore"
    git -C "$repo" add .gitignore
    status=0
    output=$(run_secret_scan "$home" "$repo" --staged) || status=$?
    [[ $status -eq 0 ]] || fail "secret scan, exception" "exit status $status: $output"
    pass "secret scan accepts a file with a !exception in .gitignore"
}

# run_hook HOME REPO [VAR=value...] prints the output of .githooks/pre-commit run in REPO with HOME, HOME/bin first on
# PATH, and the variables, ignoring the real global Git config, and returns its status.
run_hook() {
    (cd "$2" && env -i HOME="$1" PATH="$1/bin:$PATH" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
        "${@:3}" "$BASH" .githooks/pre-commit 2>&1)
}

# .githooks/pre-commit checks the staged content, not the working tree: it passes clean files, blocks a secret and a
# syntax error (also in a file found only by its shebang), and blocks shellcheck warnings when shellcheck is installed.
# It runs pre-commit, a stub here, with that file's ShellCheck hook added to SKIP, blocks the commit when pre-commit
# fails, and skips it when it is not installed.
check_pre_commit_hook() {
    local home repo output status token
    if ! command -v git >/dev/null; then
        skip "pre-commit hook" "git is not installed"
        return
    fi
    home=$(new_home)
    repo="$home/repo"
    token="ghp_""$(printf 'c%.0s' {1..36})"
    git init -q "$repo"
    mkdir -p "$repo/.githooks" "$repo/scripts" "$repo/tools"
    cp "$REPO/.githooks/pre-commit" "$repo/.githooks/pre-commit"
    cp "$REPO/scripts/check-secrets.sh" "$repo/scripts/check-secrets.sh"
    cp "$REPO/.gitignore" "$repo/.gitignore"
    # The stub pre-commit records how it was run, and fails when STUB_STATUS says.
    mkdir -p "$home/bin"
    cat >"$home/bin/pre-commit" <<'SCRIPT'
#!/usr/bin/env bash
printf '%s SKIP=%s\n' "$*" "${SKIP-}" >"$HOME/pre-commit.log"
exit "${STUB_STATUS:-0}"
SCRIPT
    chmod +x "$home/bin/pre-commit"

    cat >"$repo/tools/run" <<'SCRIPT'
#!/usr/bin/env bash
printf '%s\n' "$1"
SCRIPT
    cp "$repo/tools/run" "$repo/tool.sh"
    git -C "$repo" add tools/run tool.sh
    printf 'if then\n' >>"$repo/tool.sh"
    status=0
    output=$(run_hook "$home" "$repo") || status=$?
    [[ $status -eq 0 ]] || fail "pre-commit, clean staged content" "exit status $status: $output"
    pass "pre-commit passes clean staged content, whatever the working tree holds"

    printf 'if then\n' >>"$repo/tools/run"
    printf 'token=%s\n' "$token" >"$repo/leak.txt"
    git -C "$repo" add tools/run leak.txt
    status=0
    output=$(run_hook "$home" "$repo") || status=$?
    [[ $status -eq 1 && $output == *'tools/run'* && $output == *'failed: secret scan, bash -n'* ]] ||
        fail "pre-commit, secret and syntax error" "exit status $status: $output"
    [[ $output != *"$token"* ]] || fail "pre-commit, secret and syntax error" "the output prints a secret"
    pass "pre-commit blocks a secret and a syntax error in a file found by its shebang"

    if command -v shellcheck >/dev/null; then
        # Empty the index without touching the working tree, so only warn.sh is staged.
        git -C "$repo" read-tree --empty
        cat >"$repo/warn.sh" <<'SCRIPT'
#!/usr/bin/env bash
echo $1
SCRIPT
        git -C "$repo" add warn.sh
        status=0
        output=$(run_hook "$home" "$repo") || status=$?
        [[ $status -eq 1 && $output == *'warn.sh'* && $output == *SC2086* && $output == *'failed: shellcheck'* ]] ||
            fail "pre-commit, shellcheck" "exit status $status: $output"
        pass "pre-commit blocks shellcheck warnings"
    else
        skip "pre-commit, shellcheck" "shellcheck is not installed"
    fi

    git -C "$repo" read-tree --empty
    printf 'notes\n' >"$repo/notes.txt"
    git -C "$repo" add notes.txt
    status=0
    output=$(run_hook "$home" "$repo" SKIP=check-yaml) || status=$?
    [[ $status -eq 0 && $(<"$home/pre-commit.log") == 'run --hook-stage pre-commit SKIP=shellcheck,check-yaml' ]] ||
        fail "pre-commit, pre-commit run" "exit status $status: $output; ran: $(<"$home/pre-commit.log")"
    status=0
    output=$(run_hook "$home" "$repo" STUB_STATUS=1) || status=$?
    [[ $status -eq 1 && $output == *'failed: pre-commit run'* ]] ||
        fail "pre-commit, pre-commit run" "exit status $status: $output"
    pass "pre-commit runs pre-commit without its ShellCheck hook, and blocks when it fails"

    rm "$home/bin/pre-commit"
    if ! command -v pre-commit >/dev/null; then
        status=0
        output=$(run_hook "$home" "$repo") || status=$?
        [[ $status -eq 0 && $output == *'pre-commit is not installed'* ]] ||
            fail "pre-commit, no pre-commit" "exit status $status: $output"
        pass "pre-commit skips pre-commit when it is not installed"
    else
        skip "pre-commit, no pre-commit" "pre-commit is installed"
    fi
}

# run_installer HOME STUBS SCRIPT [VAR=value...] [-- ARG...] prints the output of an install script run with HOME, the
# stub curl first on PATH, and LOG in HOME, and returns its status.
run_installer() {
    local home=$1 stubs=$2 script=$3
    local -a vars=()
    shift 3
    while [[ $# -gt 0 && $1 != -- ]]; do
        vars+=("$1")
        shift
    done
    [[ ${1-} != -- ]] || shift
    env -i HOME="$home" PATH="$stubs:/usr/bin:/bin" LOG="$home/log" ${vars[@]+"${vars[@]}"} \
        "$BASH" "$REPO/home/.local/share/helpers/sh/$script" "$@" 2>&1
}

# The install helpers ignore ~/.curlrc, download to a file before running anything, stop on a failed download, and put
# files where they say. install-oh-my-posh.sh installs the binary for this CPU from the latest release or the version
# given, only when its SHA-256 matches the release's checksums.txt, replaces it with a rename, leaves a matching binary
# alone, and refuses an unknown CPU, a bad version, or a missing tool before downloading. install-dotnet.sh refuses a
# download that is not a script, turns its optional first argument into --channel or --version, and rejects an unknown
# one, or one given with --channel or --version, before downloading. A stub curl serves fake files and logs each URL,
# and a stub uname names the CPU, so nothing is downloaded.
check_install_scripts() {
    local home stubs status output pair fake_sum
    home=$(new_home)
    stubs="$home/stubs"
    mkdir "$stubs"
    cat >"$stubs/curl" <<'STUB'
#!/usr/bin/env bash
# Logs the URL to ~/curl.log and copies $CURL_CHECKSUMS (for a checksums.txt URL) or $CURL_SOURCE to the --output file,
# or fails like `curl --fail` on a 404. --disable must come first, so the user's ~/.curlrc cannot change it, and
# --retry 3 must be there, so a short network problem does not stop an install.
if [[ ${1-} != --disable ]]; then echo 'curl: called without --disable first' >&2; exit 2; fi
if [[ " $* " != *' --retry 3 '* ]]; then echo 'curl: called without --retry 3' >&2; exit 2; fi
out='' url=''
while [[ $# -gt 0 ]]; do
    case $1 in
        --output) out=$2; shift ;;
        https://*) url=$1 ;;
    esac
    shift
done
printf '%s\n' "$url" >>"$HOME/curl.log"
if [[ -n ${CURL_FAIL-} ]]; then echo 'curl: (22) The requested URL returned error: 404' >&2; exit 22; fi
case $url in
    */checksums.txt) cp "$CURL_CHECKSUMS" "$out" ;;
    *) cp "$CURL_SOURCE" "$out" ;;
esac
STUB
    cat >"$stubs/uname" <<'STUB'
#!/bin/sh
case $1 in -m) echo "${UNAME_M:-x86_64}" ;; *) echo Linux ;; esac
STUB
    cat >"$stubs/posh-linux-amd64" <<'STUB'
#!/usr/bin/env bash
printf 'oh-my-posh %s\n' "$*" >>"$LOG"
STUB
    fake_sum=$(sha256sum <"$stubs/posh-linux-amd64")
    fake_sum=${fake_sum%% *}
    printf '%064d  posh-linux-arm64\n%s  posh-linux-amd64\n' 1 "$fake_sum" >"$stubs/checksums.txt"
    printf '%064d  posh-linux-amd64\n' 2 >"$stubs/bad-checksums.txt"
    printf '%064d  posh-linux-arm64\n' 3 >"$stubs/other-checksums.txt"
    chmod +x "$stubs/uname"
    cat >"$stubs/dotnet-installer.sh" <<'STUB'
#!/usr/bin/env bash
printf 'dotnet-install %s\n' "$*" >>"$LOG"
STUB
    printf '<html>Not Found</html>\n' >"$stubs/error-page.html"
    chmod +x "$stubs/curl"

    status=0
    output=$(run_installer "$home" "$stubs" install-oh-my-posh.sh CURL_SOURCE="$stubs/posh-linux-amd64" \
        CURL_CHECKSUMS="$stubs/checksums.txt") || status=$?
    if [[ $status -ne 0 || $(<"$home/log") != 'oh-my-posh enable reload' || -e $home/.local/bin/.oh-my-posh.new ]] ||
        [[ $(<"$home/curl.log") != *'/releases/latest/download/checksums.txt'$'\n'*'/releases/latest/download/posh-linux-amd64' ]] ||
        ! cmp -s "$stubs/posh-linux-amd64" "$home/.local/bin/oh-my-posh" || [[ ! -x $home/.local/bin/oh-my-posh ]]; then
        fail "install-oh-my-posh.sh" "exit status $status: $output; log: $(<"$home/log"); curl: $(<"$home/curl.log")"
    fi
    status=0
    output=$(run_installer "$home" "$stubs" install-oh-my-posh.sh CURL_SOURCE="$stubs/posh-linux-amd64" \
        CURL_CHECKSUMS="$stubs/checksums.txt") || status=$?
    [[ $status -eq 0 && $output == *'already'* && $(<"$home/log") == 'oh-my-posh enable reload' ]] ||
        fail "install-oh-my-posh.sh, up to date" "exit status $status: $output; log: $(<"$home/log")"
    pass "install-oh-my-posh.sh installs the checked latest binary, enables reload once, and leaves it alone after"

    for pair in '31.9.1|v31.9.1' 'v31.9.1|v31.9.1'; do
        home=$(new_home)
        status=0
        output=$(run_installer "$home" "$stubs" install-oh-my-posh.sh CURL_SOURCE="$stubs/posh-linux-amd64" \
            CURL_CHECKSUMS="$stubs/checksums.txt" -- "${pair%%|*}") || status=$?
        [[ $status -eq 0 && $(<"$home/curl.log") == *"/releases/download/${pair#*|}/posh-linux-amd64" ]] ||
            fail "install-oh-my-posh.sh ${pair%%|*}" "exit status $status: $output; curl: $(<"$home/curl.log")"
    done
    pass "install-oh-my-posh.sh installs the version given"

    for pair in 'bad-checksums.txt|does not match its checksum' 'other-checksums.txt|lists no checksum'; do
        home=$(new_home)
        status=0
        output=$(run_installer "$home" "$stubs" install-oh-my-posh.sh CURL_SOURCE="$stubs/posh-linux-amd64" \
            CURL_CHECKSUMS="$stubs/${pair%%|*}") || status=$?
        [[ $status -eq 1 && $output == *"${pair#*|}"* && ! -e $home/.local/bin/oh-my-posh && ! -e $home/log ]] ||
            fail "install-oh-my-posh.sh, ${pair%%|*}" "exit status $status: $output"
    done
    home=$(new_home)
    status=0
    output=$(run_installer "$home" "$stubs" install-oh-my-posh.sh CURL_FAIL=1) || status=$?
    [[ $status -eq 1 && $output == *'could not download'* && ! -e $home/.local/bin/oh-my-posh && ! -e $home/log ]] ||
        fail "install-oh-my-posh.sh, failed download" "exit status $status: $output"
    pass "install-oh-my-posh.sh installs nothing when the checksum is wrong or missing, or a download fails"

    home=$(new_home)
    for pair in 'UNAME_M=riscv64|1|no Linux build' 'UNAME_M=x86_64 -- 31.9|2|not a version' "PATH=$stubs|1|missing sha256sum"; do
        status=0
        # shellcheck disable=SC2086 # the variable and the arguments are split on purpose
        output=$(run_installer "$home" "$stubs" install-oh-my-posh.sh ${pair%%|*}) || status=$?
        [[ $status -eq $(cut -d'|' -f2 <<<"$pair") && $output == *"${pair##*|}"* && ! -e $home/curl.log ]] ||
            fail "install-oh-my-posh.sh, ${pair%%|*}" "exit status $status: $output"
    done
    pass "install-oh-my-posh.sh refuses an unknown CPU, a bad version, or a missing tool before downloading"

    home=$(new_home)
    status=0
    output=$(run_installer "$home" "$stubs" install-dotnet.sh CURL_SOURCE="$stubs/dotnet-installer.sh") ||
        status=$?
    [[ $status -eq 0 && $(<"$home/log") == "dotnet-install --install-dir $home/.dotnet" &&
        -x $home/.dotnet/dotnet-install.sh ]] ||
        fail "install-dotnet.sh" "exit status $status: $output"
    pass "install-dotnet.sh installs into ~/.dotnet"

    home=$(new_home)
    status=0
    output=$(run_installer "$home" "$stubs" install-dotnet.sh CURL_SOURCE="$stubs/dotnet-installer.sh" \
        -- --install-dir "$home/custom") || status=$?
    [[ $status -eq 0 && $(<"$home/log") == "dotnet-install --install-dir $home/custom" &&
        -x $home/custom/dotnet-install.sh && ! -e $home/.dotnet ]] ||
        fail "install-dotnet.sh, --install-dir" "exit status $status: $output; log: $(<"$home/log")"
    pass "install-dotnet.sh honors a custom --install-dir"

    home=$(new_home)
    status=0
    output=$(run_installer "$home" "$stubs" install-dotnet.sh CURL_SOURCE="$stubs/error-page.html") || status=$?
    [[ $status -eq 1 && $output == *'is not a script'* && ! -e $home/log && ! -e $home/.dotnet ]] ||
        fail "install-dotnet.sh, not a script" "exit status $status: $output"
    pass "install-dotnet.sh refuses a download that is not a script"

    # Each pair is a first argument and the options it becomes.
    for pair in 'lts|--channel lts' '10|--channel 10.0' '10.0|--channel 10.0' '10.0.1xx|--channel 10.0.1xx' \
        '10.0.100|--version 10.0.100' '10.0.100-rc.2.25502.107|--version 10.0.100-rc.2.25502.107'; do
        home=$(new_home)
        status=0
        output=$(run_installer "$home" "$stubs" install-dotnet.sh CURL_SOURCE="$stubs/dotnet-installer.sh" \
            -- "${pair%%|*}" --dry-run) || status=$?
        [[ $status -eq 0 && $(<"$home/log") == "dotnet-install --install-dir $home/.dotnet ${pair#*|} --dry-run" ]] ||
            fail "install-dotnet.sh ${pair%%|*}" "exit status $status: $output; log: $(<"$home/log")"
    done
    pass "install-dotnet.sh turns a release into --channel and a version into --version"

    home=$(new_home)
    for pair in '10.0.x|10.0.x is not a release or version' '10.0 --version 10.0.100|give 10.0 or --version, not both'; do
        status=0
        # shellcheck disable=SC2086 # the arguments are split on purpose
        output=$(run_installer "$home" "$stubs" install-dotnet.sh CURL_SOURCE="$stubs/dotnet-installer.sh" \
            -- ${pair%%|*}) || status=$?
        [[ $status -eq 2 && $output == *"${pair#*|}"* && ! -e $home/log ]] ||
            fail "install-dotnet.sh ${pair%%|*}" "exit status $status: $output"
    done
    pass "install-dotnet.sh rejects an unknown release, or one with --channel or --version, before downloading"
}

# list_stubs DIR writes stand-ins into DIR for the list installers: code, dnf, rpm, apt-get, dpkg-query, and sudo. They
# keep what is installed in $HOME/installed, one name per line, and log each install in $HOME/log. BROKEN names one that
# never installs, and sudo runs its command only with SUDO=allow.
list_stubs() {
    local dir=$1 tool
    mkdir -p "$dir/code" "$dir/dnf" "$dir/apt"
    cat >"$dir/code/code" <<'SH'
#!/bin/sh
[ "$1" != --list-extensions ] || { cat "$HOME/installed"; exit 0; }
echo "code $*" >>"$HOME/log"
status=0
while [ $# -gt 0 ]; do
    if [ "$2" = "${BROKEN-}" ]; then echo "Extension '$2' not found."; status=1
    elif [ "$1" = --uninstall-extension ]; then
        grep -vixF -- "$2" "$HOME/installed" >"$HOME/left"
        cat "$HOME/left" >"$HOME/installed"
    elif [ "$2" = "${BUILT_IN-}" ]; then echo "Extension '$2' v1.0.0 is already installed. Use '--force' option to update."
    else echo "$2" >>"$HOME/installed"; fi
    shift 2
done
exit "$status"
SH
    cat >"$dir/dnf/dnf" <<'SH'
#!/bin/sh
echo "${0##*/} $*" >>"$HOME/log"
[ "$1" = install ] || exit 0
for name in "$@"; do
    case $name in -* | install | "${BROKEN-}") ;; *) echo "$name" >>"$HOME/installed" ;; esac
done
SH
    cp "$dir/dnf/dnf" "$dir/apt/apt-get"
    cat >"$dir/dnf/rpm" <<'SH'
#!/bin/sh
for name in "$@"; do :; done
grep -qxF -- "$name" "$HOME/installed"
SH
    cat >"$dir/apt/dpkg-query" <<'SH'
#!/bin/sh
grep -qxF -- "$3" "$HOME/installed" && printf 'install ok installed'
SH
    for tool in dnf apt; do
        cat >"$dir/$tool/sudo" <<'SH'
#!/bin/sh
[ "${SUDO-}" = allow ] || exit 1
[ "$1" != -n ] || shift
exec "$@"
SH
    done
    chmod +x "$dir"/*/*
}

# expect_list NAME STATUS OUTPUT LOG HELPER STUBS [VAR=value...] [-- ARG...] Runs HELPER with STUBS first on PATH, in
# LIST_HOME, and requires its exit status, output that matches the pattern OUTPUT, and exactly LOG in the log, which it
# then empties.
expect_list() {
    local name=$1 want=$2 pattern=$3 log=$4 helper=$5 stubs=$6 output status=0
    local -a vars=()
    shift 6
    while [[ $# -gt 0 && $1 != -- ]]; do
        vars+=("$1")
        shift
    done
    [[ $# -eq 0 ]] || shift
    : >"$LIST_HOME/log"
    output=$(env -i HOME="$LIST_HOME" PATH="$stubs:$TEST_ROOT/base" ${vars[@]+"${vars[@]}"} \
        "$BASH" "$REPO/home/.local/share/helpers/sh/$helper" "$@" 2>&1 </dev/null) || status=$?
    # shellcheck disable=SC2053 # OUTPUT is a pattern on purpose
    [[ $status -eq $want && $output == $pattern && $(<"$LIST_HOME/log") == "$log" ]] ||
        fail "$helper, $name" "exit status $status: $output; log: $(<"$LIST_HOME/log")"
}

# install-vscode.sh, for extensions, and install-packages.sh install only what their list names that is missing, in one
# run, and report what did not install; a bad line, a missing tool, or sudo refused changes nothing. The lists this
# repository ships parse.
check_list_installers() {
    local stubs="$TEST_ROOT/lists" list helper tool
    list_stubs "$stubs"
    # The base system's commands alone, so no real code, dnf, or apt-get is found.
    mkdir "$TEST_ROOT/base"
    for tool in cat env grep sh true; do
        ln -s "$(type -P "$tool")" "$TEST_ROOT/base/$tool"
    done
    LIST_HOME=$(new_home)
    list="$LIST_HOME/list"

    helper=install-vscode.sh
    printf 'Example.One\n' >"$LIST_HOME/installed"
    printf '# a comment\n\nexample.one\nexample.two  # after an ID\nexample.three' >"$list"
    expect_list 'dry run' 0 '*Would install: example.two example.three' '' "$helper" "$stubs/code" -- --dry-run "$list"
    expect_list 'one fails' 1 "*Extension 'example.two' not found.*not installed: example.two; *remove it from $list" \
        'code --install-extension example.two --install-extension example.three' \
        "$helper" "$stubs/code" BROKEN=example.two -- "$list"
    expect_list 'missing only' 0 '*Installed every missing extension.' \
        'code --install-extension example.two' "$helper" "$stubs/code" -- "$list"
    expect_list 'all installed' 0 '*Every listed extension is installed.' '' "$helper" "$stubs/code" -- "$list"
    expect_list 'no VS Code' 0 'Would install VS Code, then the extensions' '' "$helper" "$stubs/none" -- --dry-run "$list"
    expect_list 'no extensions' 0 'VS Code is already installed: *' '' "$helper" "$stubs/code" -- --no-extensions
    expect_list 'no list' 1 '*is missing*' '' "$helper" "$stubs/code"
    expect_list 'usage' 2 '*unexpected argument*' '' "$helper" "$stubs/code" -- "$list" extra
    printf 'example.four\n' >"$list"
    expect_list 'built in' 0 '*Installed every missing extension.' 'code --install-extension example.four' \
        "$helper" "$stubs/code" BUILT_IN=example.four -- "$list"
    printf 'Keep.Me\nExample.Old\n' >"$LIST_HOME/installed"
    printf 'example.old  # what replaces it\nexample.gone\n' >"$list"
    expect_list 'remove, dry run' 0 'Would remove: Example.Old' '' "$helper" "$stubs/code" -- --remove --dry-run "$list"
    expect_list 'remove fails' 1 '*not removed: Example.Old; *' 'code --uninstall-extension Example.Old' \
        "$helper" "$stubs/code" BROKEN=Example.Old -- --remove "$list"
    expect_list 'remove' 0 '*Removed every replaced extension.' 'code --uninstall-extension Example.Old' \
        "$helper" "$stubs/code" -- --remove "$list"
    [[ $(<"$LIST_HOME/installed") == Keep.Me ]] || fail "$helper --remove" "left: $(<"$LIST_HOME/installed")"
    expect_list 'shipped replaced' 0 'No replaced extension is installed.' '' \
        "$helper" "$stubs/code" -- --remove "$REPO/home/.config/vscode/extensions-replaced.txt"
    expect_list 'remove, no VS Code' 0 'VS Code is not installed; nothing to remove.' '' "$helper" "$stubs/none" -- --remove "$list"
    expect_list 'remove, usage' 2 '*not both*' '' "$helper" "$stubs/code" -- --remove --no-extensions
    printf 'example.one example.two\n' >"$list"
    expect_list 'two on a line' 1 '*names example.one example.two, which is not*' '' "$helper" "$stubs/code" -- "$list"
    printf 'not-an-id\n' >"$list"
    expect_list 'bad ID' 1 '*not an extension ID*' '' "$helper" "$stubs/code" -- "$list"
    for list in extensions.txt extensions-ai.txt extensions-additional.txt extensions-devtools.txt; do
        expect_list "shipped $list" 0 '*Would install: *' '' "$helper" "$stubs/code" -- --dry-run "$REPO/home/.config/vscode/$list"
    done
    list=$(grep -hv '^#' "$REPO"/home/.config/vscode/extensions* | sort -f | uniq -di)
    [[ -z $list ]] || fail "VS Code extensions" "listed twice: $list"
    list="$LIST_HOME/list"
    pass "install-vscode.sh installs only missing extensions, in one run, and reports failures"

    if [[ $EUID -eq 0 ]]; then
        skip "install-packages.sh" "the checks run as root, which needs no sudo"
        return
    fi
    helper=install-packages.sh
    printf 'one\n' >"$LIST_HOME/installed"
    printf '# a comment\n\none\ntwo  # after a name\napt:three\ndnf:Three\n' >"$list"
    expect_list 'dnf dry run' 0 'Would install with dnf: two Three' '' "$helper" "$stubs/dnf" -- --dry-run "$list"
    expect_list 'sudo refused' 1 '*needs sudo*' '' "$helper" "$stubs/dnf" -- "$list"
    expect_list 'one fails' 1 "*Three is not installed; *remove it from $list" 'dnf install -y two Three' "$helper" "$stubs/dnf" \
        SUDO=allow BROKEN=Three -- "$list"
    expect_list 'dnf' 0 'Installed with dnf: Three' 'dnf install -y Three' "$helper" "$stubs/dnf" SUDO=allow -- "$list"
    expect_list 'apt' 0 'Installed with apt: three' \
        $'apt-get update -qq\napt-get install -y -qq --no-install-recommends three' "$helper" "$stubs/apt" SUDO=allow -- "$list"
    expect_list 'all installed' 0 'Every listed package is installed.' '' "$helper" "$stubs/apt" -- "$list"
    expect_list 'no package manager' 1 '*no dnf or apt-get*' '' "$helper" "$stubs/none" -- "$list"
    expect_list 'usage' 2 '*unexpected argument*' '' "$helper" "$stubs/dnf" -- --bogus
    printf 'one two\n' >"$list"
    expect_list 'two on a line' 1 '*names one two, which is not*' '' "$helper" "$stubs/dnf" -- "$list"
    printf 'Make!\n' >"$list"
    expect_list 'bad name' 1 '*not a package name*' '' "$helper" "$stubs/dnf" -- "$list"
    for tool in dnf apt; do
        expect_list "shipped list, $tool" 0 "Would install with $tool: *" '' "$helper" "$stubs/$tool" -- \
            --dry-run "$REPO/home/.config/dotfiles/packages.txt"
    done
    list=$(grep -vE '^(#|$)|[[:space:]]# [^[:space:]]' "$REPO/home/.config/dotfiles/packages.txt") || true
    [[ -z $list ]] || fail "packages.txt" "says nothing after # about what these are for: ${list//$'\n'/, }"
    pass "install-packages.sh installs only missing packages, with dnf or apt, and only when sudo can run"
}

# init-vscode.sh creates settings.json and keybindings.json, or adds what each lacks at its start, keeping what is
# there, your values included, and a backup; a second run and --dry-run change nothing. It covers every VS Code in use
# and their profiles, and a file it cannot read is left alone without stopping the rest.
check_vscode_settings() {
    local home dir helper output status old
    local copy=workbench.action.terminal.copyAndClearSelection paste=workbench.action.terminal.paste
    helper="$REPO/home/.local/share/helpers/sh/init-vscode.sh"
    home=$(new_home)
    dir="$home/.config/Code/User"
    output=$(env -u XDG_CONFIG_HOME HOME="$home" "$BASH" "$helper" --dry-run 2>&1) || fail "init-vscode.sh --dry-run" "$output"
    [[ $output == 'Would add to '* && -z $(ls -A "$home") ]] || fail "init-vscode.sh --dry-run" "$output"
    output=$(env -u XDG_CONFIG_HOME HOME="$home" "$BASH" "$helper" 2>&1) || fail "init-vscode.sh" "$output"
    [[ $(<"$dir/settings.json") == '{
    "telemetry.telemetryLevel": "off",
    "extensions.ignoreRecommendations": true,
    "extensions.showRecommendationsOnlyOnDemand": true,
    "workbench.remoteIndicator.showExtensionRecommendations": false,
    "python.terminal.shellIntegration.enabled": false,
    "editor.rulers": [120],
    "prettier.printWidth": 120
}' && $(<"$dir/keybindings.json") == '[
    { "key": "ctrl+c", "command": "'"$copy"'",
      "when": "terminalFocus && terminalTextSelected || terminalTextSelectedInFocused" },
    { "key": "ctrl+v", "command": "'"$paste"'", "when": "terminalFocus" }
]' ]] || fail "init-vscode.sh, new files" "$output: $(cat "$dir"/*.json)"
    output=$(env -u XDG_CONFIG_HOME HOME="$home" "$BASH" "$helper" 2>&1) || fail "init-vscode.sh, again" "$output"
    [[ $output == 'Already set: '*'Already set: '* && -z $(find "$dir" -name '*.bak.*') ]] || fail "init-vscode.sh, again" "$output"

    old='// Mine
{
    "editor.fontSize": 14,
    "extensions.ignoreRecommendations": false
}'
    printf '%s\n' "$old" >"$dir/settings.json"
    printf '[]\n' >"$dir/keybindings.json"
    output=$(env -u XDG_CONFIG_HOME HOME="$home" "$BASH" "$helper" 2>&1) || fail "init-vscode.sh, existing files" "$output"
    [[ $(<"$dir/settings.json") == '// Mine
{
    "telemetry.telemetryLevel": "off",
    "extensions.showRecommendationsOnlyOnDemand": true,
    "workbench.remoteIndicator.showExtensionRecommendations": false,
    "python.terminal.shellIntegration.enabled": false,
    "editor.rulers": [120],
    "prettier.printWidth": 120,
    "editor.fontSize": 14,
    "extensions.ignoreRecommendations": false
}' && $(cat "$dir"/settings.json.bak.*) == "$old" && $(<"$dir/keybindings.json") == *"\"$paste\""* ]] ||
        fail "init-vscode.sh, existing files" "$output: $(<"$dir/settings.json")"

    home=$(new_home)
    dir="$home/.config/Code - Insiders/User"
    mkdir -p "$dir/profiles/1a2b" "$dir/profiles/builtin" "$home/.var/app/com.visualstudio.code/config/Code/User"
    printf '{}\n' >"$dir/profiles/1a2b/settings.json"
    printf '{ "inline": 1 }\n' >"$dir/settings.json"
    status=0
    output=$(env -u XDG_CONFIG_HOME HOME="$home" "$BASH" "$helper" 2>&1) || status=$?
    [[ $status -eq 1 && $output == *'Code - Insiders/User/settings.json has no line holding only {; add these yourself'* &&
        $(<"$dir/settings.json") == '{ "inline": 1 }' && ! -e $dir/profiles/builtin/settings.json ]] ||
        fail "init-vscode.sh, every VS Code" "exit status $status: $output"
    for dir in "$dir/profiles/1a2b" "$home/.var/app/com.visualstudio.code/config/Code/User"; do
        [[ $(<"$dir/settings.json") == *ignoreRecommendations* && $(<"$dir/keybindings.json") == *"\"$copy\""* ]] ||
            fail "init-vscode.sh, every VS Code" "$dir is not set: $output"
    done
    status=0
    output=$("$BASH" "$helper" extra 2>&1) || status=$?
    [[ $status -eq 2 ]] || fail "init-vscode.sh, usage" "exit status $status: $output"
    pass "init-vscode.sh hides recommendations and sets the terminal keys once, keeping your settings and a backup"
}

# install-font.sh installs the MesloLGL faces from a release whose archive matches its checksum, once, and nothing
# otherwise; FILEs are installed as they are. The curl stub copies the file a URL names from CURL_FILES.
check_font_installer() {
    local home helper="$REPO/home/.local/share/helpers/sh/install-font.sh" fonts release output status name
    if ! command -v xz >/dev/null; then
        skip "install-font.sh" "xz is not installed"
        return
    fi
    home=$(new_home)
    fonts="$home/.local/share/fonts"
    release="$home/release"
    mkdir -p "$home/bin" "$release/tree"
    cat >"$home/bin/curl" <<'SH'
#!/bin/sh
while [ $# -gt 1 ]; do
    [ "$1" != --output ] || out=$2
    shift
done
cp "$CURL_FILES/${1##*/}" "$out"
SH
    chmod +x "$home/bin/curl"
    for name in MesloLGLNerdFont-Regular MesloLGLNerdFontMono-Bold MesloLGSNerdFont-Regular; do
        printf '%s' "$name" >"$release/tree/$name.ttf"
    done
    tar -cJf "$release/Meslo.tar.xz" -C "$release/tree" MesloLGLNerdFont-Regular.ttf MesloLGLNerdFontMono-Bold.ttf MesloLGSNerdFont-Regular.ttf

    printf '%064d  Meslo.tar.xz\n' 1 >"$release/SHA-256.txt"
    status=0
    output=$(run_font_installer "$home" "$helper") || status=$?
    [[ $status -eq 1 && $output == *'does not match its checksum'* && ! -e $fonts ]] ||
        fail "install-font.sh, bad checksum" "exit status $status: $output"

    name=$(sha256sum <"$release/Meslo.tar.xz")
    printf '%064d  Hack.tar.xz\n%s  Meslo.tar.xz\n' 1 "${name%% *}" >"$release/SHA-256.txt"
    output=$(run_font_installer "$home" "$helper" --dry-run) || fail "install-font.sh --dry-run" "$output"
    [[ $output == 'Would install the Meslo Nerd Font into '* && ! -e $fonts ]] || fail "install-font.sh --dry-run" "$output"
    output=$(run_font_installer "$home" "$helper") || fail "install-font.sh" "$output"
    [[ $(cd "$fonts" && find . -type f | LC_ALL=C sort | tr '\n' ' ') == './meslolgl-nerd-font/MesloLGLNerdFont-Regular.ttf ./meslolgl-nerd-font/MesloLGLNerdFontMono-Bold.ttf ' ]] ||
        fail "install-font.sh" "$output"
    rm "$release/Meslo.tar.xz"
    output=$(run_font_installer "$home" "$helper") || fail "install-font.sh, again" "$output"
    [[ $output == *'already installed'* ]] || fail "install-font.sh, again" "$output"

    printf mine >"$home/My Font.otf"
    output=$(run_font_installer "$home" "$helper" "$home/My Font.otf") || fail "install-font.sh FILE" "$output"
    [[ $(<"$fonts/My Font.otf") == mine ]] || fail "install-font.sh FILE" "$output"
    for name in "$home/none.ttf:1:does not exist" 'notes.txt:2:not a .ttf' '--bogus:2:unexpected argument'; do
        status=0
        output=$(run_font_installer "$home" "$helper" "${name%%:*}") || status=$?
        [[ $name == *":$status:"* && $output == *"${name##*:}"* ]] || fail "install-font.sh ${name%%:*}" "exit status $status: $output"
    done
    pass "install-font.sh installs the checked Meslo Nerd Font once, or the files given"
}

# run_font_installer HOME HELPER [ARG...] runs HELPER with the curl stub in HOME.
run_font_installer() {
    local home=$1 helper=$2
    shift 2
    env -u XDG_DATA_HOME HOME="$home" PATH="$home/bin:$PATH" CURL_FILES="$home/release" "$BASH" "$helper" "$@" 2>&1
}

# run_vscode_installer HOME PACKAGER [VAR=value...] [-- ARG...] prints the output of install-vscode.sh run with HOME,
# the stubs, the package manager stub PACKAGER (dnf, apt-get, or none), and the core tools it needs on PATH, LOG and its
# system root in HOME, and returns its status.
run_vscode_installer() {
    local home=$1 packager=$2 stubs="$TEST_ROOT/vscode"
    local -a vars=()
    shift 2
    while [[ $# -gt 0 && $1 != -- ]]; do
        vars+=("$1")
        shift
    done
    [[ ${1-} != -- ]] || shift
    env -i HOME="$home" PATH="$home/bin:$stubs/$packager:$stubs/common:$stubs/core" LOG="$home/log" \
        INSTALL_VSCODE_ROOT="$home/root" ${vars[@]+"${vars[@]}"} \
        "$BASH" "$REPO/home/.local/share/helpers/sh/install-vscode.sh" --no-extensions "$@" 2>&1
}

# install-vscode.sh adds Microsoft's repository and key only when no repository file is there, runs only the system
# changes with sudo, installs code with dnf or apt, and succeeds only when code runs afterward. It does nothing when
# code is on PATH, and stops on a key that fails to download or is not a PGP key, on a system with neither dnf nor
# apt-get, and on extra arguments. A stub sudo logs each command and runs only `install`, into a test root; installing
# the package puts a stub code on PATH unless NO_CODE is set.
check_vscode_installer() {
    local stubs="$TEST_ROOT/vscode" home status output tool log key
    mkdir -p "$stubs/common" "$stubs/core" "$stubs/dnf" "$stubs/apt-get" "$stubs/none"
    for tool in bash cat chmod cp head install mkdir mktemp rm; do
        ln -s "$(command -v "$tool")" "$stubs/core/$tool"
    done
    key=$'-----BEGIN PGP PUBLIC KEY BLOCK-----\nkey\n-----END PGP PUBLIC KEY BLOCK-----'
    printf '%s\n' "$key" >"$stubs/key.asc"
    printf '<html>Not Found</html>\n' >"$stubs/error-page.html"
    cat >"$stubs/common/curl" <<'STUB'
#!/usr/bin/env bash
if [[ ${1-} != --disable ]]; then echo 'curl: called without --disable first' >&2; exit 2; fi
out=''
while [[ $# -gt 0 ]]; do
    if [[ $1 == --output ]]; then out=$2; shift; fi
    shift
done
printf 'curl\n' >>"$HOME/curl.log"
if [[ -n ${CURL_FAIL-} ]]; then echo 'curl: (22) The requested URL returned error: 404' >&2; exit 22; fi
cp "$CURL_SOURCE" "$out"
STUB
    cat >"$stubs/common/sudo" <<'STUB'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$LOG"
case $1 in
    install) "$@" ;;
    dnf | apt-get)
        if [[ $2 == install && -z ${NO_CODE-} ]]; then
            mkdir -p "$HOME/bin"
            printf '#!/usr/bin/env bash\necho 1.0.0\n' >"$HOME/bin/code"
            chmod +x "$HOME/bin/code"
        fi
        ;;
esac
STUB
    printf '#!/usr/bin/env bash\n' >"$stubs/dnf/dnf"
    printf '#!/usr/bin/env bash\n' >"$stubs/apt-get/apt-get"
    chmod +x "$stubs/common/curl" "$stubs/common/sudo" "$stubs/dnf/dnf" "$stubs/apt-get/apt-get"

    home=$(new_home)
    status=0
    output=$(run_vscode_installer "$home" dnf CURL_SOURCE="$stubs/key.asc") || status=$?
    log=$(<"$home/log")
    if [[ $status -ne 0 || $output != *'Installed VS Code'* ]] ||
        [[ $log != "sudo rpm --import "*"/microsoft.asc"$'\n'"sudo install -D -m 0644 -- "*"/vscode.repo $home/root/etc/yum.repos.d/vscode.repo"$'\n'"sudo dnf install code" ]] ||
        [[ $(<"$home/root/etc/yum.repos.d/vscode.repo") != '[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
autorefresh=1
type=rpm-md
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc' ]]; then
        fail "install-vscode.sh, dnf" "exit status $status: $output; log: $log"
    fi
    home=$(new_home)
    mkdir -p "$home/root/etc/yum.repos.d"
    : >"$home/root/etc/yum.repos.d/vscode.repo"
    status=0
    output=$(run_vscode_installer "$home" dnf CURL_SOURCE="$stubs/key.asc") || status=$?
    [[ $status -eq 0 && $(<"$home/log") == 'sudo dnf install code' && ! -e $home/curl.log ]] ||
        fail "install-vscode.sh, dnf with a repository" "exit status $status: $output; log: $(<"$home/log")"
    pass "install-vscode.sh adds the repository and key with dnf only when missing, then installs code"

    home=$(new_home)
    status=0
    output=$(run_vscode_installer "$home" apt-get CURL_SOURCE="$stubs/key.asc") || status=$?
    log=$(<"$home/log")
    if [[ $status -ne 0 || $(<"$home/root/usr/share/keyrings/microsoft-vscode.asc") != "$key" ]] ||
        [[ $log != "sudo install -D -m 0644 -- "*"/microsoft.asc $home/root/usr/share/keyrings/microsoft-vscode.asc"$'\n'"sudo install -D -m 0644 -- "*"/vscode.sources $home/root/etc/apt/sources.list.d/vscode.sources"$'\n'"sudo apt-get update"$'\n'"sudo apt-get install code" ]] ||
        [[ $(<"$home/root/etc/apt/sources.list.d/vscode.sources") != 'Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64,arm64,armhf
Signed-By: /usr/share/keyrings/microsoft-vscode.asc' ]]; then
        fail "install-vscode.sh, apt" "exit status $status: $output; log: $log"
    fi
    home=$(new_home)
    mkdir -p "$home/root/etc/apt/sources.list.d"
    : >"$home/root/etc/apt/sources.list.d/vscode.list"
    status=0
    output=$(run_vscode_installer "$home" apt-get CURL_SOURCE="$stubs/key.asc") || status=$?
    [[ $status -eq 0 && $(<"$home/log") == $'sudo apt-get update\nsudo apt-get install code' && ! -e $home/curl.log ]] ||
        fail "install-vscode.sh, apt with the package's repository" "exit status $status: $output; log: $(<"$home/log")"
    pass "install-vscode.sh adds the repository and key with apt only when missing, then installs code"

    home=$(new_home)
    mkdir -p "$home/bin"
    printf '#!/usr/bin/env bash\necho 1.0.0\n' >"$home/bin/code"
    chmod +x "$home/bin/code"
    status=0
    output=$(run_vscode_installer "$home" dnf) || status=$?
    [[ $status -eq 0 && $output == *'already installed'* && ! -e $home/log && ! -e $home/curl.log ]] ||
        fail "install-vscode.sh, installed" "exit status $status: $output"
    pass "install-vscode.sh does nothing when code is on PATH"

    for pair in "CURL_SOURCE=$stubs/error-page.html|not a PGP public key" 'CURL_FAIL=1|could not download' \
        "CURL_SOURCE=$stubs/key.asc NO_CODE=1|not available after the install"; do
        home=$(new_home)
        status=0
        # shellcheck disable=SC2086 # the variables are split on purpose
        output=$(run_vscode_installer "$home" dnf ${pair%%|*}) || status=$?
        [[ $status -eq 1 && $output == *"${pair#*|}"* ]] || fail "install-vscode.sh, ${pair%%|*}" "exit status $status: $output"
        if [[ $pair != *NO_CODE* && ( -e $home/log || -e $home/root/etc/yum.repos.d/vscode.repo ) ]]; then
            fail "install-vscode.sh, ${pair%%|*}" "it changed the system: $(cat "$home/log" 2>&1)"
        fi
    done
    home=$(new_home)
    status=0
    output=$(run_vscode_installer "$home" none CURL_SOURCE="$stubs/key.asc") || status=$?
    [[ $status -eq 1 && $output == *'no dnf or apt-get'* && ! -e $home/log ]] ||
        fail "install-vscode.sh, no package manager" "exit status $status: $output"
    status=0
    output=$(run_vscode_installer "$home" dnf -- --bogus) || status=$?
    [[ $status -eq 2 && ! -e $home/log ]] || fail "install-vscode.sh, usage" "exit status $status: $output"
    pass "install-vscode.sh stops on a bad or missing key, no package manager, no code afterward, or extra arguments"
}

# run_go_installer HOME [VAR=value...] [-- ARG...] prints the output of install-go.sh run with HOME, the stub curl and
# uname, and the core tools it needs on PATH, and returns its status.
run_go_installer() {
    local home=$1 stubs="$TEST_ROOT/go"
    local -a vars=()
    shift
    while [[ $# -gt 0 && $1 != -- ]]; do
        vars+=("$1")
        shift
    done
    [[ ${1-} != -- ]] || shift
    env -i HOME="$home" PATH="$stubs/bin:$stubs/core" CURL_LIST="$stubs/releases.json" CURL_FILES="$stubs" \
        ${vars[@]+"${vars[@]}"} "$BASH" "$REPO/home/.local/share/helpers/sh/install-go.sh" "$@" 2>&1
}

# go_archive DIR VERSION writes DIR/VERSION.linux-amd64.tar.gz, a fake toolchain whose go prints VERSION for `go env
# GOVERSION`, and prints its SHA-256.
go_archive() {
    local dir=$1 version=$2 sum
    rm -rf "$dir/tree"
    mkdir -p "$dir/tree/go/bin"
    printf '%s\ntime 2026-01-01T00:00:00Z\n' "$version" >"$dir/tree/go/VERSION"
    printf '#!/usr/bin/env bash\nif [[ $* == "env GOVERSION" ]]; then echo %s; fi\n' "$version" >"$dir/tree/go/bin/go"
    printf '#!/usr/bin/env bash\n' >"$dir/tree/go/bin/gofmt"
    chmod +x "$dir/tree/go/bin/go" "$dir/tree/go/bin/gofmt"
    tar -czf "$dir/$version.linux-amd64.tar.gz" -C "$dir/tree" go
    sum=$(sha256sum <"$dir/$version.linux-amd64.tar.gz")
    printf '%s\n' "${sum%% *}"
}

# go_release VERSION SUM prints a release entry for go.dev's JSON list, with a source file and a linux-amd64 archive,
# formatted as go.dev formats it.
go_release() {
    printf ' {\n  "version": "%s",\n  "stable": true,\n  "files": [\n' "$1"
    printf '   {\n    "filename": "%s.src.tar.gz",\n    "version": "%s",\n    "sha256": "%064d",\n    "kind": "source"\n   },\n' "$1" "$1" 0
    printf '   {\n    "filename": "%s.linux-amd64.tar.gz",\n    "os": "linux",\n    "arch": "amd64",\n    "version": "%s",\n    "sha256": "%s",\n    "kind": "archive"\n   }\n  ]\n }' "$1" "$1" "$2"
}

# install-go.sh installs the newest patch of the release one behind the latest, the latest with --latest, or the version
# given (found in the full list), only when its SHA-256 matches go.dev's list, swaps it in beside the old one, links go
# and gofmt into ~/.local/bin, and leaves a toolchain at that version alone. It refuses a wrong checksum, a version the
# list lacks, an install directory that is not a Go toolchain, a bad argument, an unknown CPU, or a missing tool,
# changing nothing, and leaves a go in ~/.local/bin that is not its link alone. It keeps a newer toolchain unless a
# version is named, reads versions with
# GOTOOLCHAIN=local, picks stable releases by number from a list in any order
# or layout, and changes nothing with --dry-run.
# A stub curl serves the list and the archives and logs each URL.
check_go_installer() {
    local stubs="$TEST_ROOT/go" home status output tool latest previous patched older pair
    mkdir -p "$stubs/bin" "$stubs/core"
    for tool in awk bash cp dirname grep gzip head ln mkdir mktemp mv readlink rm sha256sum tar uniq; do
        ln -s "$(command -v "$tool")" "$stubs/core/$tool"
    done
    cat >"$stubs/bin/curl" <<'STUB'
#!/usr/bin/env bash
if [[ ${1-} != --disable ]]; then echo 'curl: called without --disable first' >&2; exit 2; fi
out='' url=''
while [[ $# -gt 0 ]]; do
    case $1 in
        --output) out=$2; shift ;;
        https://*) url=$1 ;;
    esac
    shift
done
printf '%s\n' "$url" >>"$HOME/curl.log"
case $url in
    *'?mode=json'*) cp "$CURL_LIST" "$out" ;;
    *) cp "$CURL_FILES/${url##*/}" "$out" 2>/dev/null || { echo 'curl: (22) 404' >&2; exit 22; } ;;
esac
STUB
    cat >"$stubs/bin/uname" <<'STUB'
#!/bin/sh
case $1 in -m) echo "${UNAME_M:-x86_64}" ;; *) echo Linux ;; esac
STUB
    chmod +x "$stubs/bin/curl" "$stubs/bin/uname"
    latest=$(go_archive "$stubs" go1.27.3)
    previous=$(go_archive "$stubs" go1.26.10)
    older=$(go_archive "$stubs" go1.25.0)
    patched=$(go_archive "$stubs" go1.26.11)
    { printf '[\n'; go_release go1.27.3 "$latest"; printf ',\n'; go_release go1.26.10 "$previous"; printf ',\n'
        go_release go1.25.0 "$older"; printf '\n]\n'; } >"$stubs/releases.json"
    { printf '[\n'; go_release go1.27.3 "$latest"; printf ',\n'; go_release go1.26.10 "$(printf '%064d' 1)"
        printf '\n]\n'; } >"$stubs/bad-releases.json"
    { printf '[\n'; go_release go1.27.3 "$latest"; printf ',\n'; go_release go1.26.11 "$patched"
        printf '\n]\n'; } >"$stubs/patched-releases.json"

    home=$(new_home)
    status=0
    output=$(run_go_installer "$home") || status=$?
    if [[ $status -ne 0 || $output != *'Installed go1.26.10'* ]] ||
        [[ $(<"$home/curl.log") != $'https://go.dev/dl/?mode=json\nhttps://go.dev/dl/go1.26.10.linux-amd64.tar.gz' ]] ||
        [[ $(head -n 1 "$home/.local/share/go/VERSION") != go1.26.10 ]] ||
        [[ $(readlink "$home/.local/bin/go") != "$home/.local/share/go/bin/go" ]] ||
        [[ $(readlink "$home/.local/bin/gofmt") != "$home/.local/share/go/bin/gofmt" ]]; then
        fail "install-go.sh" "exit status $status: $output; curl: $(<"$home/curl.log")"
    fi
    status=0
    output=$(run_go_installer "$home") || status=$?
    [[ $status -eq 0 && $output == *'already installed'* && $(grep -c 'tar.gz' "$home/curl.log") -eq 1 ]] ||
        fail "install-go.sh, up to date" "exit status $status: $output"
    status=0
    output=$(run_go_installer "$home" CURL_LIST="$stubs/patched-releases.json") || status=$?
    [[ $status -eq 0 && $output == *'Installed go1.26.11'* && $(head -n 1 "$home/.local/share/go/VERSION") == go1.26.11 &&
        $(ls -A "$home/.local/share") == go ]] ||
        fail "install-go.sh, new patch" "exit status $status: $output; $(ls -A "$home/.local/share")"
    pass "install-go.sh installs the newest patch one release behind, links go and gofmt, keeps it, and moves to a new patch"

    status=0
    output=$(run_go_installer "$home" -- --latest) || status=$?
    [[ $status -eq 0 && $(head -n 1 "$home/.local/share/go/VERSION") == go1.27.3 &&
        $(ls -A "$home/.local/share") == go && -L $home/.local/bin/go ]] ||
        fail "install-go.sh --latest" "exit status $status: $output; $(ls -A "$home/.local/share")"
    status=0
    output=$(run_go_installer "$home" -- 1.25.0) || status=$?
    [[ $status -eq 0 && $(head -n 1 "$home/.local/share/go/VERSION") == go1.25.0 &&
        $(tail -n 2 "$home/curl.log") == $'https://go.dev/dl/?mode=json&include=all\nhttps://go.dev/dl/go1.25.0.linux-amd64.tar.gz' ]] ||
        fail "install-go.sh 1.25.0" "exit status $status: $output; curl: $(<"$home/curl.log")"
    pass "install-go.sh installs the latest with --latest or the version given, replacing the old toolchain"

    for pair in "CURL_LIST=$stubs/bad-releases.json|does not match its checksum" '-- 1.99.0|has no go1.99.0.linux-amd64.tar.gz'; do
        status=0
        # shellcheck disable=SC2086 # the variable and the arguments are split on purpose
        output=$(run_go_installer "$home" ${pair%%|*}) || status=$?
        [[ $status -eq 1 && $output == *"${pair#*|}"* && $(head -n 1 "$home/.local/share/go/VERSION") == go1.25.0 ]] ||
            fail "install-go.sh, ${pair%%|*}" "exit status $status: $output"
    done
    home=$(new_home)
    mkdir -p "$home/mine"
    : >"$home/mine/notes"
    status=0
    output=$(run_go_installer "$home" GO_INSTALL_DIR="$home/mine") || status=$?
    [[ $status -eq 1 && $output == *'is not a Go toolchain'* && $(ls -A "$home/mine") == notes && ! -e $home/curl.log ]] ||
        fail "install-go.sh, not a toolchain" "exit status $status: $output"
    pass "install-go.sh changes nothing on a wrong checksum, a missing version, or a directory that is not Go"

    home=$(new_home)
    mkdir -p "$home/.local/bin"
    printf 'mine\n' >"$home/.local/bin/go"
    status=0
    output=$(run_go_installer "$home") || status=$?
    [[ $status -eq 0 && $output == *'left'*'/.local/bin/go alone'* && $(<"$home/.local/bin/go") == mine &&
        -L $home/.local/bin/gofmt ]] || fail "install-go.sh, own go" "exit status $status: $output"
    pass "install-go.sh leaves a go in ~/.local/bin that is not its link alone"

    home=$(new_home)
    for pair in '-- --newest|2|not --latest or a version' 'UNAME_M=riscv64|1|no Linux build' \
        "PATH=$stubs/bin|1|missing"; do
        status=0
        # shellcheck disable=SC2086 # the variable and the arguments are split on purpose
        output=$(run_go_installer "$home" ${pair%%|*}) || status=$?
        [[ $status -eq $(cut -d'|' -f2 <<<"$pair") && $output == *"${pair##*|}"* && ! -e $home/curl.log ]] ||
            fail "install-go.sh, ${pair%%|*}" "exit status $status: $output"
    done
    status=0
    output=$(run_go_installer "$home" -- --latest 1.25.0) || status=$?
    [[ $status -eq 2 && $output == *'not both'* && ! -e $home/curl.log ]] ||
        fail "install-go.sh --latest 1.25.0" "exit status $status: $output"
    pass "install-go.sh refuses a bad argument, an unknown CPU, or a missing tool before downloading"

    # A newer toolchain, as --latest installs, stays on a plain run.
    home=$(new_home)
    status=0
    output=$(run_go_installer "$home" -- --latest) || status=$?
    [[ $status -eq 0 && $(head -n 1 "$home/.local/share/go/VERSION") == go1.27.3 ]] ||
        fail "install-go.sh --latest, new home" "exit status $status: $output"
    status=0
    output=$(run_go_installer "$home") || status=$?
    [[ $status -eq 0 && $output == *'go1.27.3 in '*' is newer than go1.26.10; left alone'* &&
        $(head -n 1 "$home/.local/share/go/VERSION") == go1.27.3 && $(grep -c 'tar.gz' "$home/curl.log") -eq 1 ]] ||
        fail "install-go.sh, newer installed" "exit status $status: $output"
    pass "install-go.sh leaves a newer toolchain alone unless a version is named"

    # Versions are read with GOTOOLCHAIN=local: this go reports another version without it, as one switched by a go.mod
    # asking for a newer toolchain would.
    cat >"$home/.local/share/go/bin/go" <<'STUB'
#!/usr/bin/env bash
if [[ ${GOTOOLCHAIN-} == local ]]; then echo go1.27.3; else echo go1.99.0; fi
STUB
    status=0
    output=$(run_go_installer "$home" -- --latest) || status=$?
    [[ $status -eq 0 && $output == *'go1.27.3 is already installed'* ]] ||
        fail "install-go.sh, GOTOOLCHAIN" "exit status $status: $output"
    pass "install-go.sh reads versions with GOTOOLCHAIN=local, so a go.mod cannot switch the toolchain"

    # --dry-run changes nothing. Releases count by version number and only when stable, wherever they are in the list,
    # and the list may be on one line.
    home=$(new_home)
    status=0
    output=$(run_go_installer "$home" -- --dry-run) || status=$?
    [[ $status -eq 0 &&
        $output == "Would install go1.26.10 from https://go.dev/dl/go1.26.10.linux-amd64.tar.gz into $home/.local/share/go." &&
        ! -e $home/.local && $(<"$home/curl.log") == 'https://go.dev/dl/?mode=json' ]] ||
        fail "install-go.sh --dry-run" "exit status $status: $output"
    { printf '['; go_release go1.26.10 "$previous"; printf ','; go_release go1.28rc1 "$(printf '%064d' 2)"; printf ','
        go_release go1.27.3 "$latest"; printf ']'; } | tr -d '\n' >"$stubs/mixed-releases.json"
    status=0
    output=$(run_go_installer "$home" CURL_LIST="$stubs/mixed-releases.json" -- --dry-run) || status=$?
    [[ $status -eq 0 && $output == 'Would install go1.26.10 from '* ]] ||
        fail "install-go.sh --dry-run, an unordered list on one line" "exit status $status: $output"
    status=0
    output=$(run_go_installer "$home" CURL_LIST="$stubs/mixed-releases.json" -- --latest --dry-run) || status=$?
    [[ $status -eq 0 && $output == 'Would install go1.27.3 from '* && ! -e $home/.local ]] ||
        fail "install-go.sh --latest --dry-run, an unordered list on one line" "exit status $status: $output"
    pass "install-go.sh --dry-run changes nothing, and picks stable releases by number from any order or layout"
}

# run_uv_installer HOME [VAR=value...] [-- ARG...] prints the output of install-uv.sh run with HOME, the stub curl and
# uname, and the core tools it needs on PATH, and returns its status.
run_uv_installer() {
    local home=$1 stubs="$TEST_ROOT/uv"
    local -a vars=()
    shift
    while [[ $# -gt 0 && $1 != -- ]]; do
        vars+=("$1")
        shift
    done
    [[ ${1-} != -- ]] || shift
    env -i HOME="$home" PATH="$stubs/bin:$stubs/core" CURL_FILES="$stubs/releases" \
        ${vars[@]+"${vars[@]}"} "$BASH" "$REPO/home/.local/share/helpers/sh/install-uv.sh" "$@" 2>&1
}

# uv_release DIR VERSION [REPORTED] writes DIR/VERSION/uv-x86_64-unknown-linux-gnu.tar.gz, a fake release whose uv and
# uvx print REPORTED (VERSION by default) for --version and log other calls, with its .sha256 file beside it.
uv_release() {
    local dir=$1/$2 reported=${3:-$2} name=uv-x86_64-unknown-linux-gnu sum tool
    rm -rf "$dir"
    mkdir -p "$dir/tree/$name"
    for tool in uv uvx; do
        # shellcheck disable=SC2016 # the stub, not this shell, expands $* and $LOG
        printf '#!/usr/bin/env bash\nif [[ $* == --version ]]; then echo "%s %s (x86_64-unknown-linux-gnu)"; else printf "%s %%s\\n" "$*" >>"$LOG"; fi\n' \
            "$tool" "$reported" "$tool" >"$dir/tree/$name/$tool"
    done
    chmod +x "$dir/tree/$name/uv" "$dir/tree/$name/uvx"
    tar -czf "$dir/$name.tar.gz" -C "$dir/tree" "$name"
    sum=$(sha256sum <"$dir/$name.tar.gz")
    printf '%s  %s\n' "${sum%% *}" "$name.tar.gz" >"$dir/$name.tar.gz.sha256"
    rm -rf "$dir/tree"
}

# install-uv.sh installs uv and uvx from the latest release, named by the GitHub API, or the version given, only when
# the archive's SHA-256 matches its .sha256 file and the unpacked uv reports that version, replaces each with a rename,
# and leaves a uv already at that version alone without downloading the archive. It refuses a wrong or missing checksum,
# a release that does not exist, an archive whose uv reports another version, an unknown CPU, a bad version, or a
# missing tool, changing nothing. A stub curl serves the API's answer, the archives, and their checksums from a
# directory per version and logs each URL.
check_uv_installer() {
    local stubs="$TEST_ROOT/uv" home status output tool pair name=uv-x86_64-unknown-linux-gnu
    mkdir -p "$stubs/bin" "$stubs/core" "$stubs/releases"
    for tool in bash cp grep head install mkdir mktemp mv rm sha256sum tar gzip; do
        ln -s "$(command -v "$tool")" "$stubs/core/$tool"
    done
    cat >"$stubs/bin/curl" <<'STUB'
#!/usr/bin/env bash
if [[ ${1-} != --disable ]]; then echo 'curl: called without --disable first' >&2; exit 2; fi
out='' url=''
while [[ $# -gt 0 ]]; do
    case $1 in
        --output) out=$2; shift ;;
        https://*) url=$1 ;;
    esac
    shift
done
printf '%s\n' "$url" >>"$HOME/curl.log"
case $url in
    https://api.github.com/*/releases/latest) printf '{\n  "tag_name": "%s",\n  "name": "%s"\n}\n' "${LATEST:-0.13.6}" "${LATEST:-0.13.6}" >"$out" ;;
    */releases/download/*) path=${url#*/releases/download/}
        cp "$CURL_FILES/$path" "$out" 2>/dev/null || { echo 'curl: (22) 404' >&2; exit 22; } ;;
    *) echo "curl: unexpected URL $url" >&2; exit 2 ;;
esac
STUB
    cat >"$stubs/bin/uname" <<'STUB'
#!/bin/sh
case $1 in -m) echo "${UNAME_M:-x86_64}" ;; *) echo Linux ;; esac
STUB
    chmod +x "$stubs/bin/curl" "$stubs/bin/uname"
    uv_release "$stubs/releases" 0.13.6
    uv_release "$stubs/releases" 0.13.5
    uv_release "$stubs/releases" 0.0.1
    printf '%064d  %s.tar.gz\n' 1 "$name" >"$stubs/releases/0.0.1/$name.tar.gz.sha256"
    uv_release "$stubs/releases" 0.0.2
    printf '%064d  %s.tar.gz\n' 2 uv-aarch64-unknown-linux-gnu >"$stubs/releases/0.0.2/$name.tar.gz.sha256"
    uv_release "$stubs/releases" 0.0.3 0.0.4

    home=$(new_home)
    status=0
    output=$(run_uv_installer "$home") || status=$?
    if [[ $status -ne 0 || $output != *'Installed uv 0.13.6'* || -e $home/.local/bin/.uv.new ]] ||
        [[ $(<"$home/curl.log") != "https://api.github.com/repos/astral-sh/uv/releases/latest"$'\n'"https://github.com/astral-sh/uv/releases/download/0.13.6/$name.tar.gz.sha256"$'\n'"https://github.com/astral-sh/uv/releases/download/0.13.6/$name.tar.gz" ]] ||
        [[ $(LOG=/dev/null "$home/.local/bin/uv" --version) != 'uv 0.13.6 '* || $(LOG=/dev/null "$home/.local/bin/uvx" --version) != 'uvx 0.13.6 '* ]]; then
        fail "install-uv.sh" "exit status $status: $output; curl: $(<"$home/curl.log")"
    fi
    status=0
    output=$(run_uv_installer "$home") || status=$?
    [[ $status -eq 0 && $output == *'already installed'* && $(grep -c 'tar.gz' "$home/curl.log") -eq 2 ]] ||
        fail "install-uv.sh, up to date" "exit status $status: $output; curl: $(<"$home/curl.log")"
    status=0
    output=$(run_uv_installer "$home" LATEST=0.13.5) || status=$?
    [[ $status -eq 0 && $output == *'Installed uv 0.13.5'* && $(LOG=/dev/null "$home/.local/bin/uv" --version) == 'uv 0.13.5 '* ]] ||
        fail "install-uv.sh, new release" "exit status $status: $output"
    pass "install-uv.sh installs the checked latest uv and uvx, leaves them alone after, and moves to a new release"

    for pair in '0.13.6|0.13.6' 'v0.13.5|0.13.5'; do
        home=$(new_home)
        status=0
        output=$(run_uv_installer "$home" -- "${pair%%|*}") || status=$?
        [[ $status -eq 0 && $(<"$home/curl.log") != *api.github.com* &&
            $(<"$home/curl.log") == *"/releases/download/${pair#*|}/$name.tar.gz" &&
            $(LOG=/dev/null "$home/.local/bin/uv" --version) == "uv ${pair#*|} "* ]] ||
            fail "install-uv.sh ${pair%%|*}" "exit status $status: $output; curl: $(<"$home/curl.log")"
    done
    pass "install-uv.sh installs the version given without asking which is latest"

    home=$(new_home)
    for pair in '0.0.1|does not match its checksum' '0.0.2|lists no checksum' '0.0.3|does not run as 0.0.3' \
        '0.99.0|could not download'; do
        status=0
        output=$(run_uv_installer "$home" -- "${pair%%|*}") || status=$?
        [[ $status -eq 1 && $output == *"${pair#*|}"* && ! -e $home/.local/bin && ! -e $home/log ]] ||
            fail "install-uv.sh, ${pair%%|*}" "exit status $status: $output"
    done
    pass "install-uv.sh installs nothing when the checksum is wrong or missing, the uv reports another version, or a download fails"

    home=$(new_home)
    for pair in 'UNAME_M=mips|1|no Linux build' 'UNAME_M=x86_64 -- 0.13|2|not a version' "PATH=$stubs/bin|1|missing"; do
        status=0
        # shellcheck disable=SC2086 # the variable and the arguments are split on purpose
        output=$(run_uv_installer "$home" ${pair%%|*}) || status=$?
        [[ $status -eq $(cut -d'|' -f2 <<<"$pair") && $output == *"${pair##*|}"* && ! -e $home/curl.log ]] ||
            fail "install-uv.sh, ${pair%%|*}" "exit status $status: $output"
    done
    pass "install-uv.sh refuses an unknown CPU, a bad version, or a missing tool before downloading"
}

# run_init_local HOME [ARG...] prints the output of init-local.sh run with HOME in an empty environment holding only the
# core utilities, and returns its status.
run_init_local() {
    local home=$1
    shift
    env -i HOME="$home" PATH=/usr/bin:/bin "$BASH" "$REPO/home/.local/share/helpers/sh/init-local.sh" "$@" 2>&1
}

# init-local.sh creates ~/.bashrc.d/local.sh, readable only by you and holding only comments, so it changes nothing
# until a line is uncommented. Each example, uncommented, runs silently, adds its PATH entry once however often the file
# runs, and passes ShellCheck. An existing file is left alone unless --force moves it to a backup first; a symlinked
# ~/.bashrc.d is never written through; --dry-run creates nothing, and an unknown argument is a usage error.
check_init_local() {
    local home other file output status examples
    local -a backups
    home=$(new_home)
    file="$home/.bashrc.d/local.sh"
    status=0
    output=$(run_init_local "$home" --dry-run) || status=$?
    [[ $status -eq 0 && $output == "Would create $file." && ! -e $home/.bashrc.d ]] ||
        fail "init-local.sh --dry-run" "exit status $status: $output"
    status=0
    output=$(run_init_local "$home" --bogus) || status=$?
    [[ $status -eq 2 && ! -e $file ]] || fail "init-local.sh, usage" "exit status $status: $output"
    pass "init-local.sh --dry-run creates nothing, and a bad argument is a usage error"

    status=0
    output=$(run_init_local "$home") || status=$?
    [[ $status -eq 0 && -f $file && $(ls -l "$file") == '-rw-------'* ]] ||
        fail "init-local.sh, create" "exit status $status: $output; $(ls -l "$file" 2>&1)"
    if grep -q -v -E '^(#|$)' "$file"; then
        fail "init-local.sh, create" "the starter sets something: $(grep -v -E '^(#|$)' "$file")"
    fi
    pass "init-local.sh creates ~/.bashrc.d/local.sh with only comments, readable only by you"

    examples="$home/examples.sh"
    "$SED_BIN" -E 's/^# ((export |alias |case |[A-Z_]+\+?=).*)$/\1/' "$file" >"$examples"
    grep -q -v -E '^(#|$)' "$examples" || fail "init-local.sh, examples" "nothing to uncomment"
    expect "init-local.sh examples run silently and add PATH once" 1 "$home" -- "$examples" <<'BASH'
source "$1"
source "$1"
count=0
IFS=: read -ra parts <<<"$PATH"
for part in "${parts[@]}"; do
    if [[ $part == "$HOME/opt/tool/bin" ]]; then count=$((count + 1)); fi
done
printf '%s' "$count"
BASH
    if command -v shellcheck >/dev/null; then
        output=$(shellcheck -- "$file" 2>&1) || fail "init-local.sh, ShellCheck" "$output"
        # oh-my-posh.sh reads OHMYPOSH_THEME, so it looks unused on its own here.
        output=$(shellcheck -s bash -e SC2034 -- "$examples" 2>&1) || fail "init-local.sh, ShellCheck" "$output"
        pass "init-local.sh starter and its uncommented examples pass ShellCheck"
    else
        skip "init-local.sh, ShellCheck" "shellcheck is not installed"
    fi

    cp "$file" "$home/starter"
    printf 'OHMYPOSH_THEME=emodipt\n' >"$file"
    status=0
    output=$(run_init_local "$home") || status=$?
    [[ $status -eq 0 && $output == *'exists; leaving it unchanged'* && $(<"$file") == 'OHMYPOSH_THEME=emodipt' ]] ||
        fail "init-local.sh, existing file" "exit status $status: $output"
    status=0
    output=$(run_init_local "$home" --force) || status=$?
    backups=("$file".bak.*)
    if [[ $status -ne 0 || ${#backups[@]} -ne 1 || ! -f ${backups[0]} ]] ||
        [[ $(<"${backups[0]}") != 'OHMYPOSH_THEME=emodipt' ]] || ! cmp -s "$home/starter" "$file"; then
        fail "init-local.sh --force" "exit status $status: $output"
    fi
    other=$(new_home)
    mkdir "$other/target"
    ln -s "$other/target" "$other/.bashrc.d"
    status=0
    output=$(run_init_local "$other") || status=$?
    [[ $status -eq 1 && $output == *'is a symlink'* && -z $(ls -A "$other/target") ]] ||
        fail "init-local.sh, symlinked directory" "exit status $status: $output"
    pass "init-local.sh keeps an existing file unless --force backs it up, and never writes through a symlink"
}

# run_init_gitconfig HOME TOOLS [ARG...] prints the output of init-gitconfig.sh run with HOME in an empty environment
# whose PATH holds only the stub directories TOOLS and the core utilities it needs, so the gpg, gh, and glab installed
# here never change the result, and returns its status.
run_init_gitconfig() {
    local home=$1 tools=$2
    shift 2
    env -i HOME="$home" PATH="$tools:$TEST_ROOT/gitconfig/core" \
        "$BASH" "$REPO/home/.local/share/helpers/sh/init-gitconfig.sh" "$@" 2>&1
}

# init-gitconfig.sh creates a starter ~/.gitconfig, after which `git config --global` writes there instead of the linked
# ~/.config/git/config. The starter sets nothing on a machine without a usable gpg secret key, gh, or glab, and turns
# each on when it is ready, naming a tool by its path unless the path needs quoting; gpg is never run without a GnuPG
# home. An existing ~/.gitconfig or a symlink in its place is left unchanged unless --force moves it to an unused backup
# name first. --dry-run changes nothing, and an unknown argument is a usage error. Stubs stand in for gpg (listing the
# keys in HOME/keys), gh, glab, and date (fixing the backup name).
check_init_gitconfig() {
    local home other output status git dir cmd tools none spaced fixed expected backup
    if ! command -v git >/dev/null; then
        skip "init-gitconfig.sh" "git is not installed"
        return
    fi
    git=$(command -v git)
    dir="$TEST_ROOT/gitconfig"
    tools="$dir/tools"
    none="$dir/none"
    spaced="$dir/spaced tools"
    fixed="$dir/fixed-date"
    mkdir -p "$dir/core" "$tools" "$none" "$spaced" "$fixed"
    for cmd in awk bash cat date mv; do
        ln -s "$(command -v "$cmd")" "$dir/core/$cmd"
    done
    cat >"$tools/gpg" <<'STUB'
#!/usr/bin/env bash
printf 'gpg %s\n' "$*" >>"$HOME/gpg.log"
cat "$HOME/keys" 2>/dev/null || true
STUB
    printf '#!/usr/bin/env bash\n' >"$tools/gh"
    cp "$tools/gh" "$tools/glab"
    cp "$tools/gh" "$spaced/gh"
    printf '#!/usr/bin/env bash\nprintf "20260102-030405\\n"\n' >"$fixed/date"
    chmod +x "$tools/gpg" "$tools/gh" "$tools/glab" "$spaced/gh" "$fixed/date"

    home=$(new_home)
    mkdir -p "$home/.config/git"
    cp "$REPO/home/.config/git/config" "$home/.config/git/config"
    expected="Would create $home/.gitconfig with:
  commit signing: off until gpg has a secret key
  github.com and gist.github.com credentials: off; gh is not installed
  gitlab.com credentials: off; glab is not installed"
    status=0
    output=$(run_init_gitconfig "$home" "$none" --dry-run) || status=$?
    [[ $status -eq 0 && $output == "$expected" && ! -e $home/.gitconfig ]] ||
        fail "init-gitconfig.sh --dry-run" "exit status $status: $output"
    status=0
    output=$(run_init_gitconfig "$home" "$none" --bogus) || status=$?
    [[ $status -eq 2 && ! -e $home/.gitconfig ]] || fail "init-gitconfig.sh, usage" "exit status $status: $output"
    pass "init-gitconfig.sh --dry-run creates nothing, and a bad argument is a usage error"

    status=0
    output=$(run_init_gitconfig "$home" "$none") || status=$?
    [[ $status -eq 0 && -f $home/.gitconfig && ! -L $home/.gitconfig ]] ||
        fail "init-gitconfig.sh, create" "exit status $status: $output"
    output=$("$git" config --file "$home/.gitconfig" --list 2>&1) ||
        fail "init-gitconfig.sh, create" "Git cannot read the starter file: $output"
    [[ -z $output ]] || fail "init-gitconfig.sh, create" "the starter file sets: $output"
    env -i HOME="$home" PATH="${git%/*}" GIT_CONFIG_NOSYSTEM=1 "$git" config --global user.name Tester
    if [[ $("$git" config --file "$home/.gitconfig" user.name) != Tester ]] ||
        ! cmp -s "$REPO/home/.config/git/config" "$home/.config/git/config"; then
        fail "init-gitconfig.sh, create" "git config --global did not write to ~/.gitconfig"
    fi
    pass "init-gitconfig.sh creates a starter ~/.gitconfig, setting nothing without gpg keys, gh, or glab, that git config --global writes to"

    other=$(new_home)
    mkdir "$other/.gnupg"
    printf 'sec:u:255:22:0123456789ABCDEF:1700000000:::u:::scESC:::+:::23::0:\n' >"$other/keys"
    expected="commit.gpgsign=true
gpg.program=$tools/gpg
credential.https://github.com.helper=
credential.https://github.com.helper=!$tools/gh auth git-credential
credential.https://gist.github.com.helper=
credential.https://gist.github.com.helper=!$tools/gh auth git-credential
credential.https://gitlab.com.helper=
credential.https://gitlab.com.helper=!$tools/glab auth git-credential"
    status=0
    output=$(run_init_gitconfig "$other" "$tools") || status=$?
    [[ $status -eq 0 && $("$git" config --file "$other/.gitconfig" --list 2>&1) == "$expected" ]] ||
        fail "init-gitconfig.sh, ready tools" "exit status $status: $output; file: $(cat "$other/.gitconfig")"
    pass "init-gitconfig.sh turns on signing with a secret key, and gh and glab credentials when installed"

    other=$(new_home)
    mkdir "$other/.gnupg"
    printf 'sec:e:255:22:0123456789ABCDEF:1600000000:1650000000::u:::scESC:::+:::23::0:\n' >"$other/keys"
    expected="credential.https://github.com.helper=
credential.https://github.com.helper=!gh auth git-credential
credential.https://gist.github.com.helper=
credential.https://gist.github.com.helper=!gh auth git-credential
credential.https://gitlab.com.helper=
credential.https://gitlab.com.helper=!$tools/glab auth git-credential"
    status=0
    output=$(run_init_gitconfig "$other" "$spaced:$tools") || status=$?
    [[ $status -eq 0 && $("$git" config --file "$other/.gitconfig" --list 2>&1) == "$expected" ]] ||
        fail "init-gitconfig.sh, expired key" "exit status $status: $output; file: $(cat "$other/.gitconfig")"
    other=$(new_home)
    status=0
    output=$(run_init_gitconfig "$other" "$tools" --dry-run) || status=$?
    [[ $status -eq 0 && $output == *'commit signing: off'* && ! -e $other/gpg.log ]] ||
        fail "init-gitconfig.sh, no GnuPG home" "exit status $status: $output"
    pass "init-gitconfig.sh skips an expired key, runs no gpg without a GnuPG home, and names a tool whose path needs quoting"

    cp "$home/.gitconfig" "$home/before"
    status=0
    output=$(run_init_gitconfig "$home" "$tools") || status=$?
    if [[ $status -ne 0 || $output != *'exists; leaving it unchanged'* ]] || ! cmp -s "$home/before" "$home/.gitconfig"; then
        fail "init-gitconfig.sh, existing file" "exit status $status: $output"
    fi
    other=$(new_home)
    ln -s "$other/missing" "$other/.gitconfig"
    status=0
    output=$(run_init_gitconfig "$other" "$tools") || status=$?
    [[ $status -eq 0 && -L $other/.gitconfig && ! -e $other/missing ]] ||
        fail "init-gitconfig.sh, symlink" "exit status $status: $output"
    pass "init-gitconfig.sh leaves an existing ~/.gitconfig or a symlink unchanged"

    backup="$home/.gitconfig.bak.20260102-030405"
    status=0
    output=$(run_init_gitconfig "$home" "$fixed" --dry-run --force) || status=$?
    if [[ $status -ne 0 || $output != "Would move $home/.gitconfig to $backup."* || -e $backup ]] ||
        ! cmp -s "$home/before" "$home/.gitconfig"; then
        fail "init-gitconfig.sh --dry-run --force" "exit status $status: $output"
    fi
    : >"$backup"
    status=0
    output=$(run_init_gitconfig "$home" "$fixed" --force) || status=$?
    if [[ $status -ne 0 || ! -f $home/.gitconfig || -n $("$git" config --file "$home/.gitconfig" --list 2>&1) ]] ||
        ! cmp -s "$home/before" "$backup.1"; then
        fail "init-gitconfig.sh --force" "exit status $status: $output"
    fi
    other=$(new_home)
    printf '[user]\n\tname = Linked\n' >"$other/target"
    ln -s "$other/target" "$other/.gitconfig"
    status=0
    output=$(run_init_gitconfig "$other" "$fixed" --force) || status=$?
    [[ $status -eq 0 && -L $other/.gitconfig.bak.20260102-030405 && -f $other/.gitconfig && ! -L $other/.gitconfig &&
        $(cat "$other/target") == *'name = Linked' ]] ||
        fail "init-gitconfig.sh --force, symlink" "exit status $status: $output"
    pass "init-gitconfig.sh --force moves the old file or symlink to an unused backup name, then writes a fresh starter"
}

# .bash_logout clears a virtual console as its outermost shell exits, with clear_console when present, and leaves other
# terminals (pts), nested shells, and systems without `tty` alone. It runs ~/.bash_logout.local when present. The tty,
# clear, and clear_console stubs report what ran.
check_bash_logout() {
    local home
    home=$(new_home)
    expect ".bash_logout clears only a console's outermost shell" 'clear|clear_console -q|||local' \
        "$home" -- "$REPO/home/.bash_logout" <<'BASH'
clear() { printf clear; }
tty() { printf '/dev/tty3\n'; }
source "$1"
printf '|'
clear_console() { printf 'clear_console %s' "$*"; }
source "$1"
printf '|'
unset -f clear_console
tty() { printf '/dev/pts/0\n'; }
source "$1"
printf '|'
unset -f tty
source "$1"
printf '|'
printf 'printf local\n' >"$HOME/.bash_logout.local"
source "$1"
BASH
    home=$(new_home)
    expect ".bash_logout, nested shell" '' "$home" SHLVL=1 -- "$REPO/home/.bash_logout" <<'BASH'
clear() { printf clear; }
tty() { printf '/dev/tty3\n'; }
source "$1"
BASH
}

# dotnet.sh puts a user install in ~/.dotnet first on PATH and its global tools last, once each, and sets DOTNET_ROOT,
# even when sourced twice.
check_dotnet_path() {
    local home
    home=$(new_home)
    mkdir -p "$home/.dotnet/tools"
    : >"$home/.dotnet/dotnet"
    chmod +x "$home/.dotnet/dotnet"
    expect "dotnet.sh PATH, user install" \
        "$home/.dotnet:/nonexistent:$home/.dotnet/tools $home/.dotnet" \
        "$home" -- "$REPO/home/.bashrc.d/dotnet.sh" <<'BASH'
for attempt in 1 2; do
    source "$1"
done
printf '%s %s' "$PATH" "$DOTNET_ROOT"
BASH
}

# render_prompt THEME HOME DIR WIDTH prints the prompt that oh-my-posh renders from the theme file THEME with HOME for
# the directory DIR at WIDTH columns, without colors (--plain), and returns its status. env -i keeps out a live Oh My
# Posh session, whose cached config would otherwise be rendered in place of --config.
render_prompt() {
    env -i HOME="$2" PATH="$PATH" LANG=en_US.UTF-8 TERM=xterm-256color \
        oh-my-posh print primary --config "$1" --shell bash --plain --pwd "$3" --terminal-width "$4" 2>&1
}

# Every theme except jandedobbeleer, which stays identical to upstream, starts its top line with the date and time on a
# 12-hour clock, preceded only by glyphs or brackets, and shows the directory on that line; a theme with a right-aligned
# part moves that part to a line of its own when the terminal is too narrow for both. Runs when oh-my-posh is installed.
# A template error would print in place of the time (with a stray % or none at all).
check_prompt_themes() {
    local home dir theme name output status top
    local clock='^[^[:alnum:]]*[A-Z][a-z]{2} [A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2} (AM|PM) [^ ]+ [0-9]{4}'
    if ! command -v oh-my-posh >/dev/null; then
        skip "oh-my-posh themes render" "oh-my-posh is not installed"
        return
    fi
    home=$(new_home)
    dir="$home/prompt-dir"
    mkdir "$dir"
    for theme in "$REPO"/home/.config/oh-my-posh/themes/*.omp.json; do
        name=${theme##*/}
        name=${name%.omp.json}
        [[ $name != jandedobbeleer ]] || continue
        status=0
        output=$(render_prompt "$theme" "$home" "$dir" 120) || status=$?
        top=${output%%$'\n'*}
        [[ $status -eq 0 && $output != *'%'* && $top =~ $clock && $top == *prompt-dir* ]] ||
            fail "$name theme" "the clock does not lead the top line (exit status $status): $output"
        if grep -q '"alignment": "right"' "$theme"; then
            status=0
            output=$(render_prompt "$theme" "$home" "$dir" 50) || status=$?
            top=${output%%$'\n'*}
            [[ $status -eq 0 && $top =~ $clock && $top != *prompt-dir* && $output == *prompt-dir* ]] ||
                fail "$name theme, narrow terminal" "exit status $status: $output"
        fi
        pass "$name theme starts its top line with the date and time"
    done
}

# oh-my-posh.sh uses the theme named by OHMYPOSH_THEME: bubblesextra by default, another theme by name, or any theme
# file by path, and leaves the plain prompt when the theme is missing. A value set in ~/.bashrc.d/local.sh applies,
# because local.sh loads first. A stub oh-my-posh prints the theme it is given, and the interactive-only guard is
# removed, because the sandbox shell is not interactive.
check_theme_selection() {
    local home themes
    home=$(new_home)
    themes="$home/.config/oh-my-posh/themes"
    mkdir -p "$themes" "$home/custom" "$home/.bashrc.d"
    : >"$themes/bubblesextra.omp.json"
    : >"$themes/jandedobbeleer.omp.json"
    : >"$themes/bubbles.omp.json"
    : >"$home/custom/mine.omp.json"
    "$SED_BIN" 's/\[\[ \$- == \*i\* \]\] && //' "$REPO/home/.bashrc.d/oh-my-posh.sh" \
        >"$home/.bashrc.d/oh-my-posh.sh"
    printf 'OHMYPOSH_THEME=bubbles\n' >"$home/.bashrc.d/local.sh"
    expect "oh-my-posh.sh theme selection" \
        "$themes/bubblesextra.omp.json|$themes/jandedobbeleer.omp.json|$home/custom/mine.omp.json||$themes/bubbles.omp.json" \
        "$home" -- "$REPO/home/.bashrc" "$SED_BIN" <<'BASH'
oh-my-posh() { printf 'printf %%s %q' "$4"; }
for theme in '' jandedobbeleer "$HOME/custom/mine.omp.json" missing; do
    OHMYPOSH_THEME=$theme
    source "$HOME/.bashrc.d/oh-my-posh.sh"
    printf '|'
done
unset OHMYPOSH_THEME
source <("$2" -n '/^# User specific environment$/,$p' "$1")
BASH
}

# check_private_files requires .gitignore to keep each machine's own files, which can hold names, emails, and keys, out
# of a commit when one is copied under home/.
check_private_files() {
    local repo path
    if ! command -v git >/dev/null; then
        skip "private files" "git is not installed"
        return
    fi
    repo=$(new_home)
    git init -q "$repo"
    cp "$REPO/.gitignore" "$repo/.gitignore"
    for path in home/.bashrc.d/local.sh home/.bash_logout.local home/.inputrc.local home/.gitconfig; do
        git -C "$repo" check-ignore -q "$path" || fail "private files" ".gitignore does not ignore $path"
    done
    pass ".gitignore keeps each machine's own files out of commits"
}

# .vimrc and tmux.conf load without errors, when vim and tmux are installed, and .vimrc sets its ruler (colorcolumn) to
# column 120.
check_editor_configs() {
    local home output status
    home=$(new_home)
    if command -v vim >/dev/null; then
        status=0
        output=$(HOME="$home" vim -N -u "$REPO/home/.vimrc" -i NONE -n -es \
            -c 'if v:errmsg != "" | cquit | endif' \
            -c 'call writefile([&colorcolumn], "/dev/stdout")' -c 'qa!' 2>&1) || status=$?
        [[ $status -eq 0 && $output == 120 ]] || fail ".vimrc loads" "exit status $status: $output"
        pass ".vimrc loads, with its ruler at column 120"
    else
        skip ".vimrc loads" "vim is not installed"
    fi
    if command -v tmux >/dev/null; then
        status=0
        # A named server (-L) keeps the socket path short and apart from real sessions. tmux exits 0 even after an
        # invalid option, printing only a message, so the output must be exactly the prefix that the file sets.
        output=$(tmux -L "dotfiles-check-$$" -f /dev/null start-server \; \
            source-file "$REPO/home/.config/tmux/tmux.conf" \; show-options -gv prefix \; \
            kill-server 2>&1) || status=$?
        [[ $status -eq 0 && $output == C-a ]] ||
            fail "tmux.conf loads" "exit status $status: $output"
        pass "tmux.conf loads"
    else
        skip "tmux.conf loads" "tmux is not installed"
    fi
}

# tmux.conf sets the terminal title to start with "tmux", and turns a window's tab red while any of its panes runs a
# privilege tool in the foreground, leaving other tabs as tmux draws them. Copies of bash named sudo and su stand in
# for the tools: sudo in a window's only pane, su in a split pane that is not the active one. A copy of sleep would not
# do: Ubuntu 26.04's coreutils are one program that acts on the name it runs as. Runs when tmux is installed.
check_tmux_status() {
    local dir socket tool attempt tabs plain sudo_tab su_tab titles title
    if ! command -v tmux >/dev/null; then
        skip "tmux status" "tmux is not installed"
        return
    fi
    dir="$TEST_ROOT/tmux-tools"
    mkdir -p "$dir"
    for tool in sudo su; do
        cp "$(command -v bash)" "$dir/$tool"
    done
    # A named server (-L) keeps the test apart from real sessions.
    socket="dotfiles-check-tabs-$$"
    tmux -L "$socket" -f "$REPO/home/.config/tmux/tmux.conf" \
        new-session -d -s check -x 160 -y 40 "sleep 30" \; \
        new-window -d -t check:2 "$dir/sudo -c 'read -r -t 30'" \; \
        new-window -d -t check:3 "sleep 30" \; \
        split-window -d -t check:3 "$dir/su -c 'read -r -t 30'" ||
        fail "tmux tabs" "could not start a tmux server"
    # The panes' programs start after tmux returns; wait until they run.
    for ((attempt = 0; attempt < 50; attempt++)); do
        [[ $(tmux -L "$socket" display -p -t check:3 '#{P:#{pane_current_command} }') == 'sleep su ' &&
            $(tmux -L "$socket" display -p -t check:2 '#{pane_current_command}') == sudo ]] && break
        sleep 0.1
    done
    tabs=$(tmux -L "$socket" display -p -t check:1 '#{E:window-status-format}' \; \
        display -p -t check:2 '#{E:window-status-format}' \; \
        display -p -t check:3 '#{E:window-status-current-format}' 2>&1)
    titles=$(tmux -L "$socket" show-options -gv set-titles 2>&1)
    title=$(tmux -L "$socket" display -p -t check:1 '#{E:set-titles-string}' 2>&1)
    tmux -L "$socket" kill-server 2>/dev/null || true
    [[ $titles == on && $title == 'tmux: check:1:'* ]] ||
        fail "tmux title" "set-titles '$titles', title '$title'"
    pass "tmux sets the terminal title, starting with tmux"
    plain=$(sed -n 1p <<<"$tabs")
    sudo_tab=$(sed -n 2p <<<"$tabs")
    su_tab=$(sed -n 3p <<<"$tabs")
    [[ $plain != *'bg=red'* && $sudo_tab == '#[bg=red,fg=white,bold]2:'* && $su_tab == '#[bg=red,fg=white,bold]3:'* ]] ||
        fail "tmux tabs" "unexpected tabs: $tabs"
    pass "tmux turns a window's tab red while a pane runs sudo or su"
}

# history.sh sets the history options and adds its save to PROMPT_COMMAND as an entry of its own, once, even when
# sourced twice: after a plain string and after an array such as oh-my-posh's, whose entries must stay untouched.
check_history() {
    local home
    home=$(new_home)
    expect "history.sh settings" \
        '100000|200000|ignoreboth:erasedups|%F %T |on|existing;__dotfiles_history_save|_omp_hook;other;__dotfiles_history_save' \
        "$home" PROMPT_COMMAND=existing -- "$REPO/home/.bashrc.d/history.sh" <<'BASH'
join() { local IFS=';'; printf '%s' "$*"; }
for attempt in 1 2; do
    source "$1"
done
histappend=off
if shopt -q histappend; then histappend=on; fi
printf '%s|%s|%s|%s|%s|%s' "$HISTSIZE" "$HISTFILESIZE" "$HISTCONTROL" "$HISTTIMEFORMAT" \
    "$histappend" "$(join "${PROMPT_COMMAND[@]}")"
PROMPT_COMMAND=(_omp_hook other)
for attempt in 1 2; do
    source "$1"
done
printf '|%s' "$(join "${PROMPT_COMMAND[@]}")"
BASH
}

# history.sh starts the archive from ~/.bash_history, readable only by you, only in an interactive shell and only once;
# its save then appends each new command with its time, once (a repeated save with no new command adds nothing), and
# keeps $?. Its interactive-only test is replaced for the sandbox shell.
check_history_archive() {
    local home
    home=$(new_home)
    printf '%s\n' 'old untimed' '#1700000000' 'git status' >"$home/.bash_history"
    expect "history.sh archive" 'none|seeded|private|1|echo one;echo two|2' "$home" PATH=/usr/bin:/bin -- \
        "$REPO/home/.bashrc.d/history.sh" "$SED_BIN" <<'BASH'
HISTFILE=$HOME/.bash_history
archive=$HOME/.local/state/bash/history
cp "$HISTFILE" "$HOME/original"
source "$1"
if [[ ! -e $archive ]]; then printf 'none|'; fi
interactive() { source <("$2" 's/\[\[ \$- == \*i\* && /[[ /' "$1"); }
interactive "$@"
printf 'x\n' >>"$HISTFILE"
interactive "$@"
if cmp -s "$HOME/original" "$archive"; then printf 'seeded|'; fi
if [[ $(ls -l "$archive") == '-rw-------'* ]]; then printf 'private|'; fi
# The first save only notes the newest entry, here this very line, and keeps $?.
set -o history
history -r
false; __dotfiles_history_save; printf '%s|' "$?"
history -s 'echo one'; __dotfiles_history_save; __dotfiles_history_save
history -s 'echo two'; __dotfiles_history_save
tail -n +4 "$archive" >"$HOME/added"
commands=() stamps=0
while IFS= read -r line; do
    if [[ $line =~ ^#[0-9]+$ ]]; then stamps=$((stamps + 1)); else commands+=("$line"); fi
done <"$HOME/added"
(IFS=';'; printf '%s|%s' "${commands[*]}" "$stamps")
BASH
}

# hgrep searches the history archive, ignoring case, and prints each match with its time, blank for a command saved
# without one: with awk's strftime, and with the shell loop when awk lacks it (a stub here). A timestamp line that
# matches is not a command. Without an archive it searches the live history.
check_hgrep() {
    local home expected mode
    home=$(new_home)
    mkdir -p "$home/noawk"
    printf '#!/bin/sh\nexit 2\n' >"$home/noawk/awk"
    chmod +x "$home/noawk/awk"
    printf '%s\n' 'old untimed git log' '#1700000000' 'git status' '#1700000100' 'echo 1700000100' \
        '#1700000200' 'GIT push' 'git second line' >"$home/archive"
    expected="                     old untimed git log
2023-11-14 22:13:20  git status
2023-11-14 22:16:40  GIT push
                     git second line
|2023-11-14 22:15:00  echo 1700000100"
    for mode in awk loop; do
        expect "hgrep, archive ($mode)" "$expected" "$home" TZ=UTC HISTARCHIVE="$home/archive" \
            PATH="$([[ $mode == loop ]] && printf '%s:' "$home/noawk")/usr/bin:/bin" -- \
            "$REPO/home/.bashrc.d/functions.sh" "$SED_BIN" <<'BASH'
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
hgrep git
printf '|'
hgrep 17000
BASH
    done
    # The live history holds the hgrep command too, which matches as well.
    expect "hgrep, live history" "    1  git from memory
    2  hgrep 'from memory'" "$home" PATH=/usr/bin:/bin -- \
        "$REPO/home/.bashrc.d/functions.sh" "$SED_BIN" <<'BASH'
source <("$2" '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1")
set -o history
history -s 'git from memory'
hgrep 'from memory'
BASH
}

# Code names the home directory "$HOME", which works quoted and everywhere, and never ~, which expands only unquoted and
# in some places. Comments and messages may say ~, and so must files that expand nothing else, such as .inputrc.
check_home_paths() {
    local found
    found=$(cd "$REPO" && find home scripts tests .githooks -type f ! -name .inputrc ! -name '*.json' ! -name .Brewfile \
        -exec grep -nE "^[^#\"']*(^|[[:space:]=(:])~/|^[^#]*(alias|expand\().*~/" {} +) || true
    [[ -z $found ]] || fail "home paths" "use \$HOME instead of ~: $found"
    pass "code names the home directory \$HOME, not ~"
}

# Every helper has the same parts: a header naming its author, usage, and exit status, then die and usage, and
# usage_error where it checks arguments itself.
check_helper_headers() {
    local helper part
    for helper in "$REPO"/home/.local/share/helpers/sh/*.sh; do
        for part in '^# Author: ' '^# Usage: ' '^# Exit status: ' '^die() {' '^usage() {' '^main "\$@"$'; do
            grep -q -- "$part" "$helper" || fail "helper headers" "${helper##*/} has no line matching $part"
        done
        if grep -q 'return 2' "$helper"; then fail "helper headers" "${helper##*/} skips usage_error"; fi
    done
    pass "every helper has the same header and functions"
}

# .bashrc appends the helpers directory once, after everything else on PATH, so a helper never shadows another command,
# even when sourced twice.
check_helpers_path() {
    local home
    home=$(new_home)
    mkdir -p "$home/.local/share/helpers/sh"
    expect ".bashrc PATH, helpers last" \
        "$home/.local/bin:$home/bin:/nonexistent:$home/.local/share/helpers/sh" \
        "$home" -- "$REPO/home/.bashrc" "$SED_BIN" <<'BASH'
for attempt in 1 2; do
    source <("$2" -n '/^# User specific environment$/,$p' "$1")
done
printf '%s' "$PATH"
BASH
}

# gcp.sh prepends an archive install's bin directory once, even when sourced twice.
check_gcloud_path() {
    local home
    home=$(new_home)
    mkdir -p "$home/google-cloud-sdk/bin"
    expect "gcp.sh PATH, archive install" "$home/google-cloud-sdk/bin:/nonexistent" \
        "$home" -- "$REPO/home/.bashrc.d/gcp.sh" <<'BASH'
for attempt in 1 2; do
    source "$1"
done
printf '%s' "$PATH"
BASH
}

# dotfiles.json is for Linux alone, and every file under home/ that its steps name exists, so a misspelled helper fails
# here and not on a new machine.
check_manifest() {
    local path paths
    grep -q '^  "platforms": \["linux"\],$' "$REPO/dotfiles.json" ||
        fail "dotfiles.json" "it does not declare platforms [\"linux\"]"
    paths=$(grep -o '"home/[^"]*"' "$REPO/dotfiles.json") || fail "dotfiles.json" "its steps name no file under home/"
    while IFS= read -r path; do
        path=${path//\"/}
        [[ -f $REPO/$path ]] || fail "dotfiles.json" "a step names $path, which does not exist"
    done <<<"$paths"
    pass "dotfiles.json is for Linux alone, and every file its steps name exists"
}

# Link, relink, status, and unlink every file under home/ in an empty home, then dry-run the setup steps.
check_manager_integration() {
    local home setup_home completion_home path state
    local -a paths=()
    home=$(new_home)
    # The expected links are every file under home/, found the way homeskillet discovers them (skipping .DS_Store and
    # .git), so nothing here lists them.
    while IFS= read -r -d '' path; do
        paths+=("${path#"$REPO/home/"}")
    done < <(find "$REPO/home" -name .git -prune -o \( -type f -o -type l \) ! -name .DS_Store -print0)
    [[ ${#paths[@]} -gt 0 ]] || fail "link" "no files found under $REPO/home"

    manage "$home" link --dry-run
    [[ -z $(ls -A "$home") ]] || fail "link --dry-run" "it changed the test home"
    pass "link --dry-run changes nothing"

    if "$MANAGER" link --repo "$REPO" --home "$home" --platform windows >/dev/null 2>&1 || [[ -n $(ls -A "$home") ]]; then
        fail "link --platform windows" "it applies to another system"
    fi
    pass "link refuses another system"

    manage "$home" link
    manage "$home" link
    for path in "${paths[@]}"; do
        [[ -L $home/$path && $(readlink "$home/$path") == "$REPO/home/$path" ]] ||
            fail "link" "$path does not link to $REPO/home/$path"
    done
    pass "link links every file under home/ and is idempotent"

    manage "$home" status
    while IFS=$'\t' read -r state _; do
        [[ $state == linked ]] || fail "status" "unexpected state '$state'"
    done <<<"$MANAGER_OUTPUT"
    pass "status reports every file linked"

    manage "$home" unlink
    for path in "${paths[@]}"; do
        [[ ! -e $home/$path && ! -L $home/$path ]] || fail "unlink" "$path remains"
    done
    pass "unlink removes every link"

    # unlink leaves parent directories behind, so the dry run gets a fresh home.
    setup_home=$(new_home)
    manage "$setup_home" setup --dry-run
    [[ -z $(ls -A "$setup_home") ]] || fail "setup --dry-run" "it changed the test home"
    pass "setup --dry-run succeeds and changes nothing"

    # homeskillet.sh, its interactive-only guard removed, loads the manager's own completion, which completes its
    # commands and this repository's setup step names; each name offered must be one dotfiles.json declares, so nothing
    # here lists them.
    completion_home=$(new_home)
    mkdir -p "$completion_home/bin"
    ln -s "$MANAGER" "$completion_home/bin/homeskillet"
    expect "homeskillet completion through the manager" 'unlink|steps' "$completion_home" \
        PATH="$completion_home/bin:/usr/bin:/bin" -- \
        "$REPO/home/.bashrc.d" "$REPO" "$SED_BIN" <<'BASH'
for file in 00-completion homeskillet; do
    source <("$3" -e 's/\[\[ \$- == \*i\* \]\] && //' -e '/^\[\[ \$- == \*i\* \]\] || return 0$/d' "$1/$file.sh")
done
__dotfiles_load_completion homeskillet
complete_words() {
    COMP_WORDS=("$@")
    COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
    _homeskillet
}
complete_words homeskillet unl
printf '%s|' "${COMPREPLY[*]}"
complete_words homeskillet setup --repo "$2" ''
for step in "${COMPREPLY[@]}"; do
    grep -q "\"name\": \"$step\"" "$2/dotfiles.json" || printf 'not a step: %s|' "$step"
done
if ((${#COMPREPLY[@]})); then printf steps; fi
BASH
}

# Main entry point for the test script. Parses arguments, sets up the environment, and runs the shell checks, then the
# manager checks when a manager is given.
main() {
    case $# in
        0) ;;
        1)
            if [[ $1 == -h || $1 == --help ]]; then
                usage
                return
            fi
            MANAGER=$(command -v -- "$1") || die "manager not found or not executable: $1"
            [[ -f $MANAGER && -x $MANAGER ]] || die "manager is not an executable file: $1"
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
    setup

    check_shell_path
    check_terminal_settings
    check_bash_logout
    check_snippets_without_tools
    check_completion_files
    check_homeskillet_completion
    check_lazy_completion
    check_completion_choices
    check_completion_loading
    check_inputrc
    check_ls_colors
    check_completion_colors
    check_fzf
    check_fzf_keys
    check_aws_region
    check_telemetry_defaults
    check_history
    check_history_archive
    check_hgrep
    check_helper_headers
    check_home_paths
    check_manifest
    check_helpers_path
    check_gcloud_path
    check_dotnet_path
    check_functions
    check_cd_shortcuts
    check_aliases
    check_secret_scan
    check_pre_commit_hook
    check_install_scripts
    check_init_gitconfig
    check_init_local
    check_vscode_installer
    check_list_installers
    check_vscode_settings
    check_font_installer
    check_go_installer
    check_uv_installer
    check_theme_selection
    check_private_files
    check_editor_configs
    check_tmux_status
    check_prompt_themes
    printf 'Shell regression checks passed.\n'

    if [[ -n $MANAGER ]]; then
        check_manager_integration
        printf 'Manager integration checks passed.\n'
    fi
}
# Invoke the main function with all script arguments.
main "$@"
