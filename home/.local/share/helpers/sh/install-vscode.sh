#!/usr/bin/env bash
# Install Visual Studio Code, from Microsoft's repository, and its extensions.
# Author: Nicholas Houle (https://github.com/nicholashoule)
#
# Usage: install-vscode.sh [--dry-run] [--no-extensions | --remove] [LIST]
#
# Adds Microsoft's VS Code package repository and its signing key, then installs the code package with dnf (Fedora,
# RHEL, and their relatives) or apt (Debian, Ubuntu, and their relatives). The package puts the code command in
# /usr/bin, and system updates keep it current; the package manager checks Microsoft's signature on every install and
# update. The key is downloaded to a file and must be a PGP public key before it is used. Only the system changes run
# with sudo (directly when run as root), and the package manager asks before it installs. Nothing happens when code is
# already on PATH, and an existing repository file, such as the one VS Code's Debian package adds, is left alone.
# Then it installs the extensions LIST, ~/.config/vscode/extensions.txt by default, names, one ID per line, such as
# golang.go; blank lines and text after # are ignored. Installed ones are left alone, since VS Code updates them itself,
# and it succeeds only when VS Code lists every one afterward. --no-extensions installs VS Code alone. --remove installs
# nothing and uninstalls the extensions LIST, ~/.config/vscode/extensions-replaced.txt by default, names instead. --dry-run
# only reports.
# INSTALL_VSCODE_ROOT, empty by default, prefixes the system paths (for testing).
# Exit status: 0 on success, 1 on failure, 2 for usage errors.
# https://code.visualstudio.com/docs/setup/linux
set -euo pipefail

# Global variables
# VS Code's rule for extension IDs: PUBLISHER.NAME.
readonly ID_RE='^[A-Za-z0-9][A-Za-z0-9-]*\.[A-Za-z0-9][A-Za-z0-9._-]*$'
readonly KEY_URL='https://packages.microsoft.com/keys/microsoft.asc'
readonly ROOT=${INSTALL_VSCODE_ROOT:-}
readonly RPM_REPO="$ROOT/etc/yum.repos.d/vscode.repo"
readonly APT_KEYRING="$ROOT/usr/share/keyrings/microsoft-vscode.asc"
readonly APT_SOURCES="$ROOT/etc/apt/sources.list.d/vscode.sources"
readonly APT_LIST="$ROOT/etc/apt/sources.list.d/vscode.list"
TMP_DIR=''

# die prints an error message and exits with status 1.
die() {
    printf 'install-vscode.sh: %s\n' "$1" >&2
    exit 1
}

# usage prints how to run the helper.
usage() {
    printf 'Usage: install-vscode.sh [--dry-run] [--no-extensions | --remove] [LIST]\n'
    printf 'Installs VS Code unless it is here, then the extensions LIST\n'
    printf '(~/.config/vscode/extensions.txt) names, one ID per line, that are missing.\n'
    printf -- '--remove uninstalls those LIST (extensions-replaced.txt there) names instead.\n'
}

# usage_error MESSAGE prints MESSAGE and the usage, and exits with status 2.
usage_error() {
    printf 'install-vscode.sh: %s\n' "$1" >&2
    usage >&2
    exit 2
}

# cleanup removes the temporary directory if it exists.
cleanup() {
    if [[ -n $TMP_DIR && -d $TMP_DIR ]]; then
        rm -rf -- "$TMP_DIR"
    fi
}

# find_code prints the code command, and fails if there is none.
find_code() {
    command -v code
}

# as_root COMMAND... runs COMMAND as root: directly when this already is root, otherwise with sudo.
as_root() {
    if [[ $EUID -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

# fetch_key downloads Microsoft's signing key to TMP_DIR/microsoft.asc and fails unless it is a PGP public key.
fetch_key() {
    local first
    curl --disable --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
        --retry 3 --output "$TMP_DIR/microsoft.asc" "$KEY_URL" || die "could not download $KEY_URL"
    first=$(head -n 1 "$TMP_DIR/microsoft.asc")
    [[ $first == '-----BEGIN PGP PUBLIC KEY BLOCK-----'* ]] || die "the download from $KEY_URL is not a PGP public key"
}

# install_dnf adds the repository with its key, when it is missing, and installs code with dnf.
install_dnf() {
    if [[ ! -e $RPM_REPO ]]; then
        fetch_key
        as_root rpm --import "$TMP_DIR/microsoft.asc"
        printf '%s\n' '[code]' 'name=Visual Studio Code' 'baseurl=https://packages.microsoft.com/yumrepos/vscode' \
            'enabled=1' 'autorefresh=1' 'type=rpm-md' 'gpgcheck=1' "gpgkey=$KEY_URL" >"$TMP_DIR/vscode.repo"
        as_root install -D -m 0644 -- "$TMP_DIR/vscode.repo" "$RPM_REPO"
    fi
    as_root dnf install code
}

# install_apt adds the repository with its key, when neither it nor the one VS Code's package adds is there, and
# installs code with apt.
install_apt() {
    if [[ ! -e $APT_SOURCES && ! -e $APT_LIST ]]; then
        fetch_key
        as_root install -D -m 0644 -- "$TMP_DIR/microsoft.asc" "$APT_KEYRING"
        printf '%s\n' 'Types: deb' 'URIs: https://packages.microsoft.com/repos/code' 'Suites: stable' \
            'Components: main' 'Architectures: amd64,arm64,armhf' "Signed-By: ${APT_KEYRING#"$ROOT"}" \
            >"$TMP_DIR/vscode.sources"
        as_root install -D -m 0644 -- "$TMP_DIR/vscode.sources" "$APT_SOURCES"
    fi
    as_root apt-get update
    as_root apt-get install code
}

# install_app installs the code package with the package manager found.
install_app() {
    local tool
    for tool in curl head mktemp; do
        command -v "$tool" >/dev/null || die "$tool is required"
    done
    if [[ $EUID -ne 0 ]]; then
        command -v sudo >/dev/null || die "sudo is required to add the repository and install the package"
    fi

    trap cleanup EXIT
    TMP_DIR=$(mktemp -d)
    if command -v dnf >/dev/null; then
        install_dnf
    elif command -v apt-get >/dev/null; then
        install_apt
    else
        die "no dnf or apt-get here; install VS Code from https://code.visualstudio.com/download"
    fi
    hash -r
}

# read_list LIST prints each extension LIST names, and fails, naming it, on a line that is not an extension ID.
read_list() {
    local line id
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%%#*}
        read -r id <<<"${line%$'\r'}"
        [[ -n $id ]] || continue
        if [[ ! $id =~ $ID_RE ]]; then
            printf 'install-vscode.sh: %s names %s, which is not an extension ID such as golang.go; code --list-extensions prints yours\n' "$1" "$id" >&2
            return 1
        fi
        printf '%s\n' "$id"
    done <"$1"
}

# missing_from INSTALLED NAMES prints each of NAMES that INSTALLED lacks; both are lists of lines, and IDs compare
# without case, as VS Code compares them.
missing_from() {
    local id
    while IFS= read -r id; do
        if [[ -n $id ]] && ! grep -qixF -- "$id" <<<"$1"; then
            printf '%s\n' "$id"
        fi
    done <<<"$2"
}

# built_in OUTPUT prints each extension that VS Code's OUTPUT says is already installed: it does not list those it comes
# with, such as Copilot Chat.
built_in() {
    local line pattern="^Extension '([^']+)'.* is already installed"
    while IFS= read -r line; do
        if [[ $line =~ $pattern ]]; then
            printf '%s\n' "${BASH_REMATCH[1]}"
        fi
    done <<<"$1"
}

# install_extensions CODE LIST DRY_RUN installs the extensions LIST names that are missing, with the command CODE, and
# checks they installed.
install_extensions() {
    local code=$1 list=$2 dry_run=$3 names installed missing id output failed
    local -a install=()
    names=$(read_list "$list") || exit 1
    installed=$("$code" --list-extensions) ||
        die "code --list-extensions failed; run it yourself to see why, with VS Code closed if it is updating"
    missing=$(missing_from "$installed" "$names")
    if [[ -z $missing ]]; then
        printf 'Every listed extension is installed.\n'
        return 0
    fi
    if [[ $dry_run == true ]]; then
        printf 'Would install: %s\n' "${missing//$'\n'/ }"
        return 0
    fi
    while IFS= read -r id; do
        install+=(--install-extension "$id")
    done <<<"$missing"
    printf 'Installing: %s\n' "${missing//$'\n'/ }"
    # One failure does not stop the others, so what is installed afterward, not the exit status, says which failed.
    output=$("$code" "${install[@]}" 2>&1) || true
    installed=$("$code" --list-extensions) || die "code --list-extensions failed after the install; run it yourself to see why"
    failed=$(missing_from "$installed"$'\n'"$(built_in "$output")" "$missing")
    if [[ -n $failed ]]; then
        printf '%s\n' "$output" >&2
        die "not installed: ${failed//$'\n'/ }; see VS Code's output above, then check each ID on https://marketplace.visualstudio.com/vscode or remove it from $list"
    fi
    printf 'Installed every missing extension.\n'
}

# remove_extensions CODE LIST DRY_RUN uninstalls the extensions LIST names that are installed, with the command CODE, and
# checks they are gone.
remove_extensions() {
    local code=$1 list=$2 dry_run=$3 names installed present id output left
    local -a arguments=()
    names=$(read_list "$list") || exit 1
    installed=$("$code" --list-extensions) ||
        die "code --list-extensions failed; run it yourself to see why, with VS Code closed if it is updating"
    present=$(grep -ixF -- "$names" <<<"$installed") || true
    if [[ -z $names || -z $present ]]; then
        printf 'No replaced extension is installed.\n'
        return 0
    fi
    if [[ $dry_run == true ]]; then
        printf 'Would remove: %s\n' "${present//$'\n'/ }"
        return 0
    fi
    while IFS= read -r id; do
        arguments+=(--uninstall-extension "$id")
    done <<<"$present"
    printf 'Removing: %s\n' "${present//$'\n'/ }"
    output=$("$code" "${arguments[@]}" 2>&1) || true
    installed=$("$code" --list-extensions) || die "code --list-extensions failed after the removal; run it yourself to see why"
    left=$(grep -ixF -- "$present" <<<"$installed") || true
    if [[ -n $left ]]; then
        printf '%s\n' "$output" >&2
        die "not removed: ${left//$'\n'/ }; see VS Code's output above, and remove first any extension that needs it"
    fi
    printf 'Removed every replaced extension.\n'
}

# main installs VS Code unless it is here, then the extensions, or removes those replaced.
main() {
    local dry_run=false extensions=true remove=false list='' code
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h | --help)
                usage
                return 0
                ;;
            --dry-run) dry_run=true ;;
            --no-extensions) extensions=false ;;
            --remove) remove=true ;;
            *)
                [[ $1 != -* && -z $list ]] || usage_error "unexpected argument $1"
                list=$1
                ;;
        esac
        shift
    done
    [[ $extensions == true || $remove == false ]] || usage_error "give --no-extensions or --remove, not both"
    if [[ $remove == true ]]; then
        list=${list:-$HOME/.config/vscode/extensions-replaced.txt}
    fi
    list=${list:-$HOME/.config/vscode/extensions.txt}
    [[ $extensions == false || -f $list ]] ||
        die "$list is missing; link this repository with homeskillet first, name a LIST, or pass --no-extensions"
    if [[ $remove == true ]]; then
        if code=$(find_code); then
            remove_extensions "$code" "$list" "$dry_run"
        else
            printf 'VS Code is not installed; nothing to remove.\n'
        fi
        return
    fi
    if code=$(find_code); then
        printf 'VS Code is already installed: %s\n' "$code"
    elif [[ $dry_run == true ]]; then
        printf 'Would install VS Code, then the extensions\n'
        return 0
    else
        install_app
        code=$(find_code) || die "the code command is not available after the install"
        "$code" --version >/dev/null || die "the code command is not available after the install: $code does not run"
        printf 'Installed VS Code: %s\n' "$code"
    fi
    [[ $extensions == false ]] || install_extensions "$code" "$list" "$dry_run"
}
# Execute the main function with all command-line arguments.
main "$@"
