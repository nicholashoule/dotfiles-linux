#!/usr/bin/env bash
# Install a font for the current user: the Meslo Nerd Font, or your own files.
# Author: Nicholas Houle (https://github.com/nicholashoule)
#
# Usage: install-font.sh [--dry-run] [FILE...]
#
# Without FILE, downloads the Meslo Nerd Font, whose icons prompts such as Oh My Posh and Starship show, from the latest
# Nerd Fonts release, checks it against the release's SHA-256, and installs the MesloLGL faces the terminals here use.
# With FILE, installs those .ttf, .otf, or .ttc files. Fonts go into ~/.local/share/fonts, where one already there is
# left alone. --dry-run only reports.
# Exit status: 0 when the fonts are installed, 1 on failure, 2 for usage errors.
# https://github.com/ryanoasis/nerd-fonts/releases
set -euo pipefail

# Global variables
readonly RELEASE_URL='https://github.com/ryanoasis/nerd-fonts/releases/latest/download'
readonly ARCHIVE='Meslo.tar.xz'
readonly FONT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts"
readonly MESLO_DIR="$FONT_DIR/meslolgl-nerd-font"
TMP_DIR=''

# die prints an error message and exits with status 1.
die() {
    printf 'install-font.sh: %s\n' "$1" >&2
    exit 1
}

# usage prints how to run the helper.
usage() {
    printf 'Usage: install-font.sh [--dry-run] [FILE...]\n'
    printf 'Installs the Meslo Nerd Font, or the font FILEs, for this user.\n'
}

# usage_error MESSAGE prints MESSAGE and the usage, and exits with status 2.
usage_error() {
    printf 'install-font.sh: %s\n' "$1" >&2
    usage >&2
    exit 2
}

# cleanup removes the temporary directory if it exists.
cleanup() {
    if [[ -n $TMP_DIR && -d $TMP_DIR ]]; then
        rm -rf -- "$TMP_DIR"
    fi
}

# fetch NAME downloads NAME from the release into TMP_DIR over HTTPS only.
fetch() {
    curl --disable --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
        --retry 3 --output "$TMP_DIR/$1" "$RELEASE_URL/$1" ||
        die "could not download $RELEASE_URL/$1; check your connection, then run this again"
}

# expected_sum CHECKSUMS NAME prints the SHA-256 that CHECKSUMS lists for NAME, or fails when it lists none.
expected_sum() {
    local sum name
    while read -r sum name; do
        if [[ $name == "$2" && $sum =~ ^[0-9a-f]{64}$ ]]; then
            printf '%s\n' "$sum"
            return 0
        fi
    done <"$1"
    return 1
}

# fetch_meslo downloads the font, checks it, and unpacks its MesloLGL faces into TMP_DIR.
fetch_meslo() {
    local tool expected actual
    local -a missing=()
    for tool in curl sha256sum tar xz; do
        command -v "$tool" >/dev/null || missing+=("$tool")
    done
    [[ ${#missing[@]} -eq 0 ]] || die "missing ${missing[*]}; install them with your package manager"
    fetch SHA-256.txt
    expected=$(expected_sum "$TMP_DIR/SHA-256.txt" "$ARCHIVE") || die "$RELEASE_URL/SHA-256.txt lists no checksum for $ARCHIVE"
    fetch "$ARCHIVE"
    actual=$(sha256sum <"$TMP_DIR/$ARCHIVE")
    [[ ${actual%% *} == "$expected" ]] || die "$ARCHIVE does not match its checksum; nothing was installed"
    tar -xJf "$TMP_DIR/$ARCHIVE" -C "$TMP_DIR" --wildcards 'MesloLGLNerdFont*.ttf' ||
        die "$ARCHIVE holds no MesloLGL font; nothing was installed"
}

# main installs the files given, or the Meslo Nerd Font, and refreshes the font cache, so programs see them.
main() {
    local dry_run=false dir=$FONT_DIR file added=0
    local -a files=()
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h | --help)
                usage
                return 0
                ;;
            --dry-run) dry_run=true ;;
            -*) usage_error "unexpected argument $1" ;;
            *.ttf | *.otf | *.ttc | *.TTF | *.OTF | *.TTC)
                [[ -f $1 ]] || die "$1 does not exist; check the path"
                files+=("$1")
                ;;
            *) usage_error "$1 is not a .ttf, .otf, or .ttc font file" ;;
        esac
        shift
    done
    if [[ ${#files[@]} -eq 0 ]]; then
        if [[ -f $MESLO_DIR/MesloLGLNerdFont-Regular.ttf ]]; then
            printf 'The Meslo Nerd Font is already installed in %s\n' "$MESLO_DIR"
            return 0
        fi
        if [[ $dry_run == true ]]; then
            printf 'Would install the Meslo Nerd Font into %s\n' "$MESLO_DIR"
            return 0
        fi
        trap cleanup EXIT
        TMP_DIR=$(mktemp -d)
        fetch_meslo
        files=("$TMP_DIR"/MesloLGLNerdFont*.ttf)
        dir=$MESLO_DIR
    fi
    for file in "${files[@]}"; do
        if [[ -e $dir/${file##*/} ]]; then
            printf '%s is already installed in %s\n' "${file##*/}" "$dir"
        elif [[ $dry_run == true ]]; then
            printf 'Would install %s into %s\n' "${file##*/}" "$dir"
        else
            install -D -m 0644 -- "$file" "$dir/${file##*/}"
            added=$((added + 1))
        fi
    done
    [[ $added -gt 0 ]] || return 0
    if command -v fc-cache >/dev/null; then
        fc-cache -f "$dir" || die "fc-cache failed; run it yourself so programs see the fonts"
    fi
    printf 'Installed %s font files into %s; restart open programs to use them\n' "$added" "$dir"
}
# Execute the main function with all command-line arguments.
main "$@"
