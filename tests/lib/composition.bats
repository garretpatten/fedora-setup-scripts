#!/usr/bin/env bats
# Composition tests for the orchestrators under src/scripts/ (install/all.sh,
# install/cli.sh, config/all.sh, run-install.sh, run-config.sh, master.sh).
# Each test stages the real orchestrator plus the real lib helpers into a
# sandbox tree and replaces only the leaf scripts with recording stubs, so the
# wiring between phases is what gets asserted — the layer the CI containers
# cover too slowly to iterate on. Also guards the #21 fix: parallel PIDs
# captured through $(...) instead of $! ran the "parallel" phase serially and
# made wait(1) fail, so no src/scripts file may do that again.
# shellcheck disable=SC2016 # the literal '$(parallel_run' and stub bodies are the point

setup() {
    load ../helpers/setup
    common_setup
}

teardown() {
    cleanup_staged_temp_dir
    common_teardown
}

# --- staging helpers ---------------------------------------------------------

# Stage a minimal src/scripts tree with the real lib helpers. The staged
# env.sh derives TEMP_DIR from each orchestrator's PID, so BASH_ENV records
# every one of those PIDs and teardown removes the /tmp directories they
# created (no host residue).
stage_scripts_tree() {
    STAGE="$SANDBOX/stage"
    STAGE_SCRIPTS="$STAGE/src/scripts"
    STAGE_INFO="$SANDBOX/stage-info"
    mkdir -p "$STAGE_SCRIPTS/lib" "$STAGE_INFO"
    cp "$LIB_DIR/env.sh" "$LIB_DIR/run.sh" "$STAGE_SCRIPTS/lib/"
    export STAGE_INFO
    cat >"$SANDBOX/bash-env.sh" <<'SCRIPT'
printf '%s\n' "$$" >>"$STAGE_INFO/pids" 2>/dev/null || true
SCRIPT
    export BASH_ENV="$SANDBOX/bash-env.sh"
}

# Pre-seed the standalone dotfiles clone the orchestrators ensure up front,
# as an empty git repository, so ensure_dotfiles_clone never reaches the
# network and its submodule init succeeds quietly.
seed_dotfiles_clone() {
    mkdir -p "$HOME/Projects/dotfiles"
    git -C "$HOME/Projects/dotfiles" init -q
}

# Write a recording stub for a leaf script (path relative to src/scripts/).
# The stub logs "leaf <rel> [args]"; $2 appends a bespoke shell snippet for
# markers or waits.
stub_leaf() {
    local rel="$1"
    local extra="${2:-}"
    local path="$STAGE_SCRIPTS/$rel"
    mkdir -p "$(dirname "$path")"
    {
        cat <<SCRIPT
#!/bin/bash
if [[ \$# -gt 0 ]]; then
    printf 'leaf $rel %s\n' "\$*" >>"\$STUB_CALL_LOG"
else
    printf 'leaf $rel\n' >>"\$STUB_CALL_LOG"
fi
SCRIPT
        if [[ -n "$extra" ]]; then
            printf '%s\n' "$extra"
        fi
    } >"$path"
}

# Stage install/all.sh with the real libs, one-entry package lists, and stubs
# for every leaf script it references. A missing stub fails loudly on stderr,
# so a new ASYNC_SCRIPTS/RPM_SCRIPTS entry forces this file to grow a stub.
stage_install_all() {
    stage_scripts_tree
    mkdir -p "$STAGE_SCRIPTS/install"
    cp "$REPO_ROOT/src/scripts/install/all.sh" "$STAGE_SCRIPTS/install/all.sh"
    cp "$LIB_DIR/dnf-packages.sh" "$LIB_DIR/dnf-repo-add.sh" "$LIB_DIR/parallel.sh" \
        "$STAGE_SCRIPTS/lib/"

    local pkg_set
    mkdir -p "$STAGE_SCRIPTS/install/packages"
    for pkg_set in base shell media desktop productivity lsp dev extra-cli \
        fastfetch optional-desktop third-party-desktop third-party-cli lsp-optional; do
        printf '%s-pkg\n' "$pkg_set" >"$STAGE_SCRIPTS/install/packages/$pkg_set.packages"
    done

    stub_leaf install/repos/setup.sh
    stub_leaf install/apps/protonvpn-install.sh
    stub_leaf install/dev/git-credential-libsecret.sh
    stub_leaf install/dev/go.sh
    stub_leaf install/shell/ghostty.sh
    stub_leaf install/apps/pass-cli.sh
    stub_leaf install/post-install/all.sh

    local rpm_script
    for rpm_script in chrome etcher proton-pass zoom bruno; do
        stub_leaf "install/apps/$rpm_script.sh"
    done

    local async_script
    for async_script in dev/projects.sh dev/nvm.sh dev/rustup.sh dev/cursor-cli.sh dev/ollama.sh \
        dev/semgrep.sh dev/ruby-gems.sh dev/vue-cli.sh dev/language-servers.sh \
        shell/meslo-nerd-font.sh shell/oh-my-posh.sh \
        apps/hacking-repos.sh apps/ufw-docker.sh apps/flatpaks.sh; do
        stub_leaf "install/$async_script"
    done
}

# Remove every TEMP_DIR the staged runs created under /tmp (see
# stage_scripts_tree). The recorded list also catches stub-process PIDs whose
# directories never existed; rm -rf simply no-ops for them.
cleanup_staged_temp_dir() {
    if [[ -n "${STAGE_INFO:-}" && -s "$STAGE_INFO/pids" ]]; then
        local pid_line stage_temp
        while IFS= read -r pid_line; do
            stage_temp="/tmp/fedora-setup-$pid_line"
            if [[ "$stage_temp" =~ ^/tmp/fedora-setup-[0-9]+$ ]]; then
                rm -rf "$stage_temp"
            fi
        done < <(sort -u "$STAGE_INFO/pids")
    fi
}

# --- regression guard (#21) --------------------------------------------------

@test "no src/scripts file captures a parallel_run PID through command substitution" {
    run grep -rnF '$(parallel_run' "$REPO_ROOT/src/scripts"
    assert_failure
    assert_output ""
}

@test "the command-substitution guard catches a reintroduced capture" {
    cat >"$SANDBOX/regression.sh" <<'SCRIPT'
PIDS+=("$(parallel_run_best_effort "$DIR/$script")")
SCRIPT
    run grep -rnF '$(parallel_run' "$SANDBOX/regression.sh"
    assert_success
    assert_output --partial '$(parallel_run_best_effort'
}

# --- install/all.sh ----------------------------------------------------------

@test "install/all.sh runs async jobs in parallel with PIDs captured in the caller shell" {
    stage_install_all
    OVERLAP_DIR="$SANDBOX/overlap"
    export OVERLAP_DIR
    mkdir -p "$OVERLAP_DIR"

    # nvm (an async job) holds the phase open until rustup (the next one) has
    # really started. If the jobs were serialized like the #21 bug, nvm would
    # give up long before rustup runs, so overlap-confirmed would not exist.
    stub_leaf install/dev/nvm.sh 'touch "$OVERLAP_DIR/nvm-started"
i=0
while [[ ! -f "$OVERLAP_DIR/rustup-started" && "$i" -lt 200000 ]]; do
    i=$((i + 1))
done
if [[ -f "$OVERLAP_DIR/rustup-started" ]]; then
    touch "$OVERLAP_DIR/overlap-confirmed"
fi
touch "$OVERLAP_DIR/nvm-finished"'
    stub_leaf install/dev/rustup.sh 'i=0
while [[ ! -f "$OVERLAP_DIR/nvm-started" && "$i" -lt 200000 ]]; do
    i=$((i + 1))
done
touch "$OVERLAP_DIR/rustup-started"'

    run --separate-stderr bash "$STAGE_SCRIPTS/install/all.sh"
    assert_success
    # wait(1) only succeeds for children of the caller shell: PIDs captured
    # through $(...) would print WARNING lines here and miss the marker.
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" ""
    assert_file_exists "$OVERLAP_DIR/rustup-started"
    assert_file_exists "$OVERLAP_DIR/nvm-finished"
    assert_file_exists "$OVERLAP_DIR/overlap-confirmed"
    assert_stub_call '^leaf install/repos/setup.sh$'
    assert_stub_call '^leaf install/dev/projects.sh$'
    assert_stub_call '^leaf install/dev/nvm.sh$'
    assert_stub_call '^leaf install/dev/rustup.sh$'
    assert_stub_call '^sudo dnf install -y base-pkg$'
}

@test "install/all.sh --cli skips desktop-only packages and scripts" {
    stage_install_all
    run --separate-stderr bash "$STAGE_SCRIPTS/install/all.sh" --cli
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" ""
    assert_stub_call '^sudo dnf install -y base-pkg$'
    assert_stub_call '^leaf install/repos/setup.sh$'
    assert_stub_call '^leaf install/dev/nvm.sh$'
    assert_stub_call '^leaf install/apps/pass-cli.sh$'
    assert_stub_call '^leaf install/post-install/all.sh$'
    refute_stub_call 'media-pkg'
    refute_stub_call 'desktop-pkg'
    refute_stub_call 'productivity-pkg'
    refute_stub_call 'optional-desktop-pkg'
    refute_stub_call 'third-party-desktop-pkg'
    refute_stub_call 'flatpaks'
    refute_stub_call 'protonvpn'
    refute_stub_call 'chrome'
    refute_stub_call 'etcher'
    refute_stub_call 'proton-pass'
    refute_stub_call 'zoom'
    refute_stub_call 'bruno'
}

@test "install/cli.sh runs install/all.sh in CLI mode" {
    stage_install_all
    cp "$REPO_ROOT/src/scripts/install/cli.sh" "$STAGE_SCRIPTS/install/cli.sh"
    run --separate-stderr bash "$STAGE_SCRIPTS/install/cli.sh"
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" ""
    refute_stub_call 'flatpaks'
    assert_stub_call '^leaf install/dev/nvm.sh$'
}

# --- run-install.sh ----------------------------------------------------------

stage_run_install() {
    stage_scripts_tree
    cp "$REPO_ROOT/src/scripts/run-install.sh" "$STAGE_SCRIPTS/run-install.sh"
    stub_leaf install/cli.sh
    stub_leaf install/all.sh
}

@test "run-install.sh dispatches cli (dashes stripped) to install/cli.sh" {
    stage_run_install
    run bash "$STAGE_SCRIPTS/run-install.sh" cli
    assert_success
    assert_stub_calls "leaf install/cli.sh"
    run bash "$STAGE_SCRIPTS/run-install.sh" --cli
    assert_success
    assert_stub_calls "leaf install/cli.sh" "leaf install/cli.sh"
}

@test "run-install.sh dispatches all, installs, and a missing argument to install/all.sh" {
    stage_run_install
    run bash "$STAGE_SCRIPTS/run-install.sh" all
    assert_success
    run bash "$STAGE_SCRIPTS/run-install.sh" installs
    assert_success
    run bash "$STAGE_SCRIPTS/run-install.sh"
    assert_success
    assert_stub_calls \
        "leaf install/all.sh" \
        "leaf install/all.sh" \
        "leaf install/all.sh"
}

@test "run-install.sh rejects an unknown target with usage on stderr" {
    stage_run_install
    run --separate-stderr bash "$STAGE_SCRIPTS/run-install.sh" bogus
    assert_failure 1
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "Usage: $STAGE_SCRIPTS/run-install.sh {cli|all}"
    assert_stub_calls
}

# --- run-config.sh -----------------------------------------------------------

stage_run_config() {
    stage_scripts_tree
    cp "$REPO_ROOT/src/scripts/run-config.sh" "$STAGE_SCRIPTS/run-config.sh"
    cp "$LIB_DIR/dotfiles-install.sh" "$LIB_DIR/zsh-login.sh" "$STAGE_SCRIPTS/lib/"
    seed_dotfiles_clone
    stub_leaf config/all.sh
}

@test "run-config.sh ensures the dotfiles clone and the zsh guard, then config/all.sh" {
    stage_run_config
    run --separate-stderr bash "$STAGE_SCRIPTS/run-config.sh"
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" ""
    assert_file_exists "$HOME/.dotfiles_path"
    assert_equal "$(cat "$HOME/.dotfiles_path")" "$HOME/Projects/dotfiles"
    assert_stub_calls "leaf config/all.sh"
}

# --- master.sh ---------------------------------------------------------------

stage_master() {
    stage_scripts_tree
    cp "$REPO_ROOT/src/scripts/master.sh" "$STAGE_SCRIPTS/master.sh"
    cp "$LIB_DIR/dotfiles-install.sh" "$LIB_DIR/zsh-login.sh" "$STAGE_SCRIPTS/lib/"
    seed_dotfiles_clone
    stub_leaf install/preflight/all.sh
    stub_leaf config/system/all.sh
    stub_leaf config/home/all.sh
    stub_leaf install/all.sh
    stub_leaf config/dev/all.sh
    stub_leaf config/security/all.sh
    stub_leaf config/shell/all.sh
}

@test "master.sh runs preflight, system and home config, install, then the rest in order" {
    stage_master
    run bash "$STAGE_SCRIPTS/master.sh"
    assert_success
    assert_stub_calls \
        "leaf install/preflight/all.sh" \
        "leaf config/system/all.sh" \
        "leaf config/home/all.sh" \
        "leaf install/all.sh" \
        "leaf config/system/all.sh" \
        "leaf config/dev/all.sh" \
        "leaf config/security/all.sh" \
        "leaf config/shell/all.sh"
}

# --- config/all.sh -----------------------------------------------------------

stage_config_all() {
    stage_scripts_tree
    mkdir -p "$STAGE_SCRIPTS/config"
    cp "$REPO_ROOT/src/scripts/config/all.sh" "$STAGE_SCRIPTS/config/all.sh"
    stub_leaf config/system/all.sh
    stub_leaf config/home/all.sh
    stub_leaf config/dev/all.sh
    stub_leaf config/security/all.sh
    stub_leaf config/shell/all.sh
}

@test "config/all.sh runs the category scripts in order" {
    stage_config_all
    run bash "$STAGE_SCRIPTS/config/all.sh"
    assert_success
    assert_stub_calls \
        "leaf config/system/all.sh" \
        "leaf config/home/all.sh" \
        "leaf config/dev/all.sh" \
        "leaf config/security/all.sh" \
        "leaf config/shell/all.sh"
}
