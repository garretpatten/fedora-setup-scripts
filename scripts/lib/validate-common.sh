#!/bin/bash

FAILURES=0
PASS_TOTAL=0
OPTIONAL_TOTAL=0

section() {
    printf '\n== %s ==\n' "$1"
}

# Record a passing check. A detail starting with "optional" marks a check
# that unconditionally passes (container/host limitations), counted
# separately so the summary shows how many checks were really verified.
pass() {
    local name="$1"
    local detail="${2:-}"
    if [[ "$detail" == optional* ]]; then
        OPTIONAL_TOTAL=$((OPTIONAL_TOTAL + 1))
    else
        PASS_TOTAL=$((PASS_TOTAL + 1))
    fi
    if [[ -n "$detail" ]]; then
        printf '  ok  %-28s %s\n' "$name" "$detail"
    else
        printf '  ok  %s\n' "$name"
    fi
}

fail() {
    local name="$1"
    local detail="${2:-not found}"
    printf '  FAIL %-28s %s\n' "$name" "$detail" >&2
    FAILURES=$((FAILURES + 1))
}

version_of() {
    local cmd=("$@")
    "${cmd[@]}" 2>/dev/null | head -n1 | tr -d '\r' || true
}

check_version() {
    local name="$1"
    shift
    local rc=0
    "$@" >/dev/null 2>&1 || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        pass "$name" "$(version_of "$@")"
    else
        fail "$name" "expected: $*"
    fi
}

check_command() {
    local name="$1"
    local bin="$2"
    if command -v "$bin" >/dev/null 2>&1; then
        pass "$name" "$(command -v "$bin")"
    else
        fail "$name" "command not in PATH: $bin"
    fi
}

check_rpm() {
    local name="$1"
    local pkg="$2"
    if rpm -q "$pkg" >/dev/null 2>&1; then
        pass "$name" "$(rpm -q "$pkg" 2>/dev/null | head -n1)"
    else
        fail "$name" "rpm package missing: $pkg"
    fi
}

check_path() {
    local name="$1"
    local path="$2"
    if [[ -e "$path" ]]; then
        pass "$name" "$path"
    else
        fail "$name" "missing path: $path"
    fi
}

# Standalone dotfiles clone: ~/.dotfiles_path when provisioning wrote it,
# else the canonical ~/Projects/dotfiles.
clone_root() {
    local root
    if [[ -r "$HOME/.dotfiles_path" ]]; then
        root="$(tr -d '[:space:]' <"$HOME/.dotfiles_path")"
        if [[ -n "$root" ]]; then
            printf '%s' "$root"
            return 0
        fi
    fi
    printf '%s' "$HOME/Projects/dotfiles"
}

# Assert a path exists and resolves (through any symlink chain) into the
# dotfiles clone — Tier-1 dirs, files inside them, and hybrid links.
check_clone_path() {
    local name="$1"
    local path="$2"
    local clone resolved
    if [[ ! -e "$path" ]]; then
        fail "$name" "missing path: $path"
        return 0
    fi
    clone="$(clone_root)"
    resolved="$(readlink -f "$path")"
    if [[ "$resolved" == "$clone"* ]]; then
        pass "$name" "$path -> $resolved"
    else
        fail "$name" "not linked into the clone: $path"
    fi
}

flatpak_installed() {
    local app_id="$1"
    flatpak list --app --columns=application 2>/dev/null | grep -qx "$app_id"
}

check_flatpak() {
    local name="$1"
    local app_id="$2"
    if flatpak_installed "$app_id"; then
        pass "$name" "flatpak: $app_id"
    else
        fail "$name" "flatpak app missing: $app_id"
    fi
}

finish_validation() {
    local label="$1"
    local total=$((PASS_TOTAL + OPTIONAL_TOTAL))
    printf '\n'
    if [[ "$FAILURES" -gt 0 ]]; then
        printf '%s failed: %d check(s).\n' "$label" "$FAILURES" >&2
        exit 1
    fi
    if [[ "$OPTIONAL_TOTAL" -gt 0 ]]; then
        printf '%s passed: %d check(s), %d optional.\n' "$label" "$total" "$OPTIONAL_TOTAL"
    else
        printf '%s passed: %d check(s).\n' "$label" "$total"
    fi
}
