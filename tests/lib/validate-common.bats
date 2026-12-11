#!/usr/bin/env bats
# Unit tests for scripts/lib/validate-common.sh, the shared validate-gate
# helpers: output format, failure counting, check_version / check_command /
# check_rpm / check_path / check_flatpak (rpm and flatpak stubbed, probe
# commands written into the sandbox), and the optional-pass count that
# finish_validation surfaces.
# Each @test runs in its own subshell, so per-test stub-state changes are intentional.
# shellcheck disable=SC2030,SC2031

setup() {
    load ../helpers/setup
    common_setup
    # shellcheck source=../../scripts/lib/validate-common.sh
    source "$REPO_ROOT/scripts/lib/validate-common.sh"
}

teardown() {
    common_teardown
}

# Expected pass/fail lines, formatted exactly like validate-common.sh.
ok_line() {
    if [[ -n "${2:-}" ]]; then
        printf '  ok  %-28s %s' "$1" "$2"
    else
        printf '  ok  %s' "$1"
    fi
}

fail_line() {
    printf '  FAIL %-28s %s' "$1" "${2:-}"
}

# Write a small probe command into the sandbox bin dir.
make_probe() {
    local name="$1" body="$2"
    mkdir -p "$SANDBOX/bin"
    {
        echo '#!/bin/bash'
        printf '%s\n' "$body"
    } >"$SANDBOX/bin/$name"
    chmod +x "$SANDBOX/bin/$name"
}

@test "section prints the banner" {
    run section 'Packages'
    assert_success
    assert_output --partial '== Packages =='
}

@test "pass prints ok with the name, padded when a detail is present" {
    run pass curl
    assert_success
    assert_output "  ok  curl"
    run pass bat 'bat 0.24.0'
    assert_success
    assert_output "$(ok_line bat 'bat 0.24.0')"
}

@test "pass counts optional passes separately from real ones" {
    pass curl
    pass bat 'bat 0.24.0'
    pass flatpak-zap 'optional (desktop flatpak skipped in CLI mode)'
    assert_equal "$PASS_TOTAL" 2
    assert_equal "$OPTIONAL_TOTAL" 1
}

@test "fail prints FAIL on stderr and counts the failure" {
    run --separate-stderr fail curl 'expected: curl --version'
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "$(fail_line curl 'expected: curl --version')"
    fail curl 'expected: curl --version'
    assert_equal "$FAILURES" 1
}

@test "version_of keeps the first line and strips carriage returns" {
    make_probe version-ok 'printf "tool 1.2.3\r\nsecond line\r\n"'
    run version_of "$SANDBOX/bin/version-ok" --flag
    assert_success
    assert_output "tool 1.2.3"
}

@test "check_version passes with the command's version output" {
    make_probe probe-ok 'printf "probe 1.2.3\n"'
    run check_version probe "$SANDBOX/bin/probe-ok" --version
    assert_success
    assert_output "$(ok_line probe 'probe 1.2.3')"
}

@test "check_version fails and counts when the command errors" {
    make_probe probe-bad 'exit 7'
    run --separate-stderr check_version probe "$SANDBOX/bin/probe-bad" --version
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "$(fail_line probe "$SANDBOX/bin/probe-bad --version")"
    check_version probe "$SANDBOX/bin/probe-bad" --version
    assert_equal "$FAILURES" 1
}

@test "check_command passes for a binary on PATH and fails otherwise" {
    make_probe present 'true'
    PATH="$SANDBOX/bin:$PATH"
    run check_command probe present
    assert_success
    assert_output --partial "$SANDBOX/bin/present"
    run --separate-stderr check_command probe absent-binary
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "$(fail_line probe 'command not in PATH: absent-binary')"
}

@test "check_rpm passes for an installed package and fails for a missing one" {
    export RPM_STUB_INSTALLED="foo bar"
    run check_rpm foo-rpm foo
    assert_success
    assert_output "  ok  foo-rpm"
    run --separate-stderr check_rpm gone-rpm gone
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "$(fail_line gone-rpm 'rpm package missing: gone')"
    check_rpm gone-rpm gone
    assert_equal "$FAILURES" 1
}

@test "check_path passes for an existing path and fails for a missing one" {
    touch "$SANDBOX/a-file"
    run check_path a-file "$SANDBOX/a-file"
    assert_success
    assert_output "$(ok_line a-file "$SANDBOX/a-file")"
    run --separate-stderr check_path missing "$SANDBOX/not-here"
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "$(fail_line missing "missing path: $SANDBOX/not-here")"
}

@test "clone_root reads ~/.dotfiles_path and falls back to ~/Projects/dotfiles" {
    run clone_root
    assert_output "$HOME/Projects/dotfiles"
    printf '%s\n' "$SANDBOX/custom-clone" >"$HOME/.dotfiles_path"
    run clone_root
    assert_output "$SANDBOX/custom-clone"
}

@test "check_clone_path passes for a path linked into the clone and fails otherwise" {
    mkdir -p "$HOME/Projects/dotfiles/config/nvim" "$HOME/.config" "$SANDBOX/elsewhere"
    ln -s "$HOME/Projects/dotfiles/config/nvim" "$HOME/.config/nvim"
    run check_clone_path nvim "$HOME/.config/nvim"
    assert_success
    assert_output "$(ok_line nvim "$HOME/.config/nvim -> $HOME/Projects/dotfiles/config/nvim")"
    ln -s "$SANDBOX/elsewhere" "$HOME/.config/other"
    run --separate-stderr check_clone_path other "$HOME/.config/other"
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "$(fail_line other "not linked into the clone: $HOME/.config/other")"
    run --separate-stderr check_clone_path gone "$HOME/.config/gone"
    assert_equal "$stderr" "$(fail_line gone "missing path: $HOME/.config/gone")"
    check_clone_path other "$HOME/.config/other" 2>/dev/null
    assert_equal "$FAILURES" 1
}

@test "flatpak_installed matches exact app ids from the flatpak list" {
    export FLATPAK_STUB_INSTALLED=$'com.example.App\norg.other.Thing'
    run flatpak_installed com.example.App
    assert_success
    run flatpak_installed com.gone.App
    assert_failure
    run flatpak_installed example.App
    assert_failure
}

@test "check_flatpak passes for an installed app and fails for a missing one" {
    export FLATPAK_STUB_INSTALLED="com.example.App"
    run check_flatpak example com.example.App
    assert_success
    assert_output "$(ok_line example 'flatpak: com.example.App')"
    run --separate-stderr check_flatpak gone com.gone.App
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "$(fail_line gone 'flatpak app missing: com.gone.App')"
}

@test "finish_validation summarizes the counts and exits 0 when nothing failed" {
    pass curl
    pass flatpak-zap 'optional (desktop flatpak skipped in CLI mode)'
    run finish_validation 'Gate validation'
    assert_success
    assert_output "$(printf '\nGate validation passed: 2 check(s), 1 optional.')"
}

@test "finish_validation reports the failure count and exits 1" {
    fail one 'not found'
    fail two
    run --separate-stderr finish_validation 'Gate validation'
    assert_failure 1
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "Gate validation failed: 2 check(s)."
}
