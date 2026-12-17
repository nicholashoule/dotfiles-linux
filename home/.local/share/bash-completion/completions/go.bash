# shellcheck shell=bash
# Completes go's commands, those of go help, mod, telemetry, and work, and then file names. Go writes no completion of
# its own.
# https://pkg.go.dev/cmd/go
_go() {
    local commands='bug build clean doc env fix fmt generate get help install list mod run telemetry test tool version vet work'
    local cur=${COMP_WORDS[COMP_CWORD]} words=''
    COMPREPLY=()
    case $COMP_CWORD:${COMP_WORDS[1]} in
        1:*) words=$commands ;;
        2:help) words=$commands ;;
        2:mod) words='download edit graph init tidy vendor verify why' ;;
        2:telemetry) words='local off on' ;;
        2:work) words='edit init sync use vendor' ;;
    esac
    [[ -z $words ]] || mapfile -t COMPREPLY < <(compgen -W "$words" -- "$cur")
}
complete -o default -F _go go
