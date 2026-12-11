#!/usr/bin/env bats
# Data-file lints over the real repository data: the repo manifest, package
# lists, flatpak app IDs, and the dotfiles manifest. The slow container jobs
# only consume these at install time, and the dispatchers silently ignore
# unknown manifest kinds, so a typo is invisible until a real install; these
# tests catch it at unit speed.

setup() {
    load ../helpers/setup
    common_setup
}

teardown() {
    common_teardown
}

# True for a data line (not a comment, not blank).
is_data_line() {
    if [[ "$1" =~ ^[[:space:]]*# ]]; then
        return 1
    fi
    if [[ -z "${1// /}" ]]; then
        return 1
    fi
    return 0
}

@test "repos/manifest lines use a known kind with well-formed arguments" {
    local manifest="$REPO_ROOT/src/scripts/install/repos/manifest"
    local errors="" line kind rest arg2 arg3

    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! is_data_line "$line"; then
            continue
        fi
        IFS='|' read -r kind rest <<<"$line"
        case "$kind" in
        docker | brave | rpmfusion-free)
            if [[ -n "${rest// /}" ]]; then
                errors+="unexpected argument for '$kind': $line"$'\n'
            fi
            ;;
        nodesource)
            IFS='|' read -r _kind arg2 _unused <<<"$line"
            if [[ ! "$arg2" =~ ^[0-9]+$ ]]; then
                errors+="nodesource needs a numeric Node major: $line"$'\n'
            fi
            ;;
        copr)
            IFS='|' read -r _kind arg2 _unused <<<"$line"
            if [[ ! "$arg2" =~ ^[[:alnum:]][[:alnum:]_.-]*/[[:alnum:]][[:alnum:]_.-]*$ ]]; then
                errors+="copr needs owner/project: $line"$'\n'
            fi
            ;;
        rpm-key)
            IFS='|' read -r _kind arg2 arg3 _unused <<<"$line"
            if [[ ! "$arg2" =~ ^https?://[^[:space:]]+$ || -z "$arg3" ]]; then
                errors+="rpm-key needs a key URL and id: $line"$'\n'
            fi
            ;;
        repo-url)
            IFS='|' read -r _kind arg2 arg3 _unused <<<"$line"
            if [[ ! "$arg2" =~ ^https?://[^[:space:]]+$ || ! "$arg3" =~ ^/[^[:space:]]*$ ]]; then
                errors+="repo-url needs a URL and an absolute path: $line"$'\n'
            fi
            ;;
        *)
            errors+="unknown kind '$kind': $line"$'\n'
            ;;
        esac
    done <"$manifest"

    if [[ -n "$errors" ]]; then
        fail "$errors"
    fi
}

@test "package lists hold plausible dnf package names" {
    local errors="" file line
    while IFS= read -r -d '' file; do
        while IFS= read -r line || [[ -n "$line" ]]; do
            if ! is_data_line "$line"; then
                continue
            fi
            if [[ ! "$line" =~ ^[[:alnum:]][A-Za-z0-9._+-]*$ ]]; then
                errors+="${file##*/}: implausible package name: $line"$'\n'
            fi
        done <"$file"
    done < <(find "$REPO_ROOT/src/scripts/install/packages" -maxdepth 1 -name '*.packages' -print0 | sort -z)

    if [[ -n "$errors" ]]; then
        fail "$errors"
    fi
}

@test "flatpaks.txt entries are reverse-DNS flatpak app IDs" {
    local errors="" line
    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! is_data_line "$line"; then
            continue
        fi
        if [[ ! "$line" =~ ^[[:alnum:]-]+(\.[[:alnum:]-]+){2,}$ ]]; then
            errors+="not a reverse-DNS app id: $line"$'\n'
        fi
    done <"$REPO_ROOT/src/scripts/install/flatpaks.txt"

    if [[ -n "$errors" ]]; then
        fail "$errors"
    fi
}

@test "dotfiles.manifest entries are well-formed file or link lines" {
    # Sources live in the standalone ~/Projects/dotfiles clone, not in this
    # repository, so only the line format is checked here.
    local errors="" line kind rel_src dest
    while IFS= read -r line || [[ -n "$line" ]]; do
        if ! is_data_line "$line"; then
            continue
        fi
        read -r kind rel_src dest _unused <<<"$line"
        if [[ ("$kind" != file && "$kind" != link) || -z "$rel_src" || -z "$dest" ]]; then
            errors+="expected 'file|link <src> <dest>': $line"$'\n'
            continue
        fi
        if [[ "${rel_src:0:1}" == "/" || "$rel_src" == *..* ]]; then
            errors+="source must be relative to the dotfiles clone: $line"$'\n'
        fi
        if [[ "${dest:0:1}" != "~" && "${dest:0:1}" != "/" ]]; then
            errors+="destination must start with ~ or /: $line"$'\n'
        fi
    done <"$REPO_ROOT/src/scripts/config/dotfiles.manifest"

    if [[ -n "$errors" ]]; then
        fail "$errors"
    fi
}
