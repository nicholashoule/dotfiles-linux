#!/usr/bin/env bash
# Install the general command-line packages a list names that are missing.
# Author: Nicholas Houle (https://github.com/nicholashoule)
#
# Usage: install-packages.sh [--dry-run] [LIST]
#
# Uses dnf (Fedora, RHEL, and their relatives) or apt (Debian, Ubuntu, and their relatives). LIST,
# ~/.config/dotfiles/packages.txt by default, names one package per line; blank lines and text after # are ignored, and a
# name that starts with apt: or dnf: is used only with that package manager. Installed packages are left alone, so
# nothing runs when all of them are. Installing needs root, through sudo, which asks for your password only at a
# terminal: run unattended without it cached, the helper says what it needs and fails rather than wait. --dry-run
# reports what it would install.
# Exit status: 0 when every package is installed, 1 on failure, 2 for usage errors.
set -euo pipefail

# Global variables
readonly NAME_RE='^[A-Za-z0-9][A-Za-z0-9+._-]*$'
MANAGER=''

# die prints an error message and exits with status 1.
die() {
    printf 'install-packages.sh: %s\n' "$1" >&2
    exit 1
}

# usage prints how to run the helper.
usage() {
    printf 'Usage: install-packages.sh [--dry-run] [LIST]\n'
    printf 'Installs the packages LIST (~/.config/dotfiles/packages.txt) names, one per line,\n'
    printf 'that are missing, with dnf or apt and sudo.\n'
}

# usage_error MESSAGE prints MESSAGE and the usage, and exits with status 2.
usage_error() {
    printf 'install-packages.sh: %s\n' "$1" >&2
    usage >&2
    exit 2
}

# read_list LIST prints each package LIST names for MANAGER, and fails, naming it, on a line that is not a package name.
read_list() {
    local line name
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%%#*}
        read -r name <<<"${line%$'\r'}"
        case $name in
            '') continue ;;
            "$MANAGER":*) name=${name#*:} ;;
            apt:* | dnf:*) continue ;;
        esac
        if [[ ! $name =~ $NAME_RE ]]; then
            printf 'install-packages.sh: %s names %s, which is not a package name; write one per line, with # before comments\n' "$1" "$name" >&2
            return 1
        fi
        printf '%s\n' "$name"
    done <"$1"
}

# is_installed PACKAGE succeeds when PACKAGE, or on dnf systems a package that provides it, is installed.
is_installed() {
    if [[ $MANAGER == dnf ]]; then
        rpm -q --quiet --whatprovides "$1"
    else
        [[ $(dpkg-query -W -f="\${Status}" "$1" 2>/dev/null) == 'install ok installed' ]]
    fi
}

# as_root COMMAND... runs COMMAND as root: directly when this already is root, otherwise with sudo.
as_root() {
    if [[ $EUID -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

# can_sudo succeeds when sudo runs without a password, or can ask for one at a terminal and gets it.
can_sudo() {
    [[ $EUID -eq 0 ]] || sudo -n true 2>/dev/null || { [[ -t 0 ]] && sudo -v; }
}

# install_missing PACKAGE... installs them with MANAGER.
install_missing() {
    if [[ $MANAGER == dnf ]]; then
        as_root dnf install -y "$@"
    else
        as_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq &&
            as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$@"
    fi
}

# main reads the list, installs what is missing, and checks it installed.
main() {
    local dry_run=false list='' names package
    local -a missing=() failed=()
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h | --help)
                usage
                return 0
                ;;
            --dry-run) dry_run=true ;;
            *)
                [[ $1 != -* && -z $list ]] || usage_error "unexpected argument $1"
                list=$1
                ;;
        esac
        shift
    done
    list=${list:-$HOME/.config/dotfiles/packages.txt}
    [[ -f $list ]] || die "$list is missing; link this repository with homeskillet first, or name a LIST"
    if command -v dnf >/dev/null; then
        MANAGER=dnf
    elif command -v apt-get >/dev/null; then
        MANAGER=apt
    else
        die "no dnf or apt-get here; install the packages $list names yourself"
    fi
    names=$(read_list "$list") || exit 1
    while IFS= read -r package; do
        if [[ -n $package ]] && ! is_installed "$package"; then
            missing+=("$package")
        fi
    done <<<"$names"
    if [[ ${#missing[@]} -eq 0 ]]; then
        printf 'Every listed package is installed.\n'
        return 0
    fi
    if [[ $dry_run == true ]]; then
        printf 'Would install with %s: %s\n' "$MANAGER" "${missing[*]}"
        return 0
    fi
    can_sudo || die "installing ${missing[*]} needs sudo, which can ask for your password only at a terminal; run install-packages.sh at one"
    install_missing "${missing[@]}" || die "$MANAGER could not install ${missing[*]}; see its output above, and remove from $list a name this system does not offer"
    for package in "${missing[@]}"; do
        is_installed "$package" || failed+=("$package")
    done
    [[ ${#failed[@]} -eq 0 ]] || die "$MANAGER finished, but ${failed[*]} is not installed; check that name with $MANAGER search, or remove it from $list"
    printf 'Installed with %s: %s\n' "$MANAGER" "${missing[*]}"
}
# Execute the main function with all command-line arguments.
main "$@"
