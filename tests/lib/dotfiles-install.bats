#!/usr/bin/env bats
# Unit tests for src/scripts/lib/dotfiles-install.sh.
# The dotfiles source is a sandboxed standalone clone at ~/Projects/dotfiles
# (a copy of tests/fixtures/dotfiles); HOME / XDG_CONFIG_HOME live in the
# sandbox and nothing touches the network.
# Literal "~" arguments are intentional: expand_home_path does the expansion.
# shellcheck disable=SC2030,SC2031,SC2088

setup() {
    load ../helpers/setup
    common_setup
    # shellcheck source=../../src/scripts/lib/dotfiles-install.sh
    source "$LIB_DIR/dotfiles-install.sh"
    # Model the real machine: dotfiles live in a standalone clone under HOME.
    CLONE="$HOME/Projects/dotfiles"
    export CLONE
    mkdir -p "$CLONE"
    cp -a "$FIXTURES_DIR/dotfiles/." "$CLONE/"
}

teardown() {
    common_teardown
}

# seed_dotfiles_repo <dir> = a local git repo standing in for
# garretpatten/dotfiles, so on-demand cloning is tested without the network.
seed_dotfiles_repo() {
    local dir="$1"
    cp -a "$FIXTURES_DIR/dotfiles" "$dir"
    git -C "$dir" init -q
    git -C "$dir" add -A
    git -C "$dir" commit -q -m "fixture"
}

# --- expand_home_path --------------------------------------------------------

@test "expand_home_path expands ~ and ~/ to HOME" {
    run expand_home_path "~"
    assert_output "$HOME"
    run expand_home_path "~/.config/app/file"
    assert_output "$HOME/.config/app/file"
}

@test "expand_home_path leaves other paths unchanged" {
    run expand_home_path "/etc/hosts"
    assert_output "/etc/hosts"
    run expand_home_path "relative/path"
    assert_output "relative/path"
    run expand_home_path "~otheruser/file"
    assert_output "~otheruser/file"
}

# --- dotfiles_root / ensure_dotfiles_clone -----------------------------------

@test "dotfiles_root returns the standalone clone at ~/Projects/dotfiles" {
    run dotfiles_root
    assert_success
    assert_output "$CLONE"
}

@test "dotfiles_root clones the dotfiles repo when the clone is missing" {
    rm -rf "$CLONE"
    seed_dotfiles_repo "$SANDBOX/dotfiles-seed"
    DOTFILES_REPO="$SANDBOX/dotfiles-seed" run --separate-stderr dotfiles_root
    assert_success
    assert_output "$CLONE"
    assert_file_exists "$CLONE/config/nvim/init.lua"
    assert_dir_exists "$CLONE/.git"
}

@test "dotfiles_root fails when the clone is missing and cloning fails" {
    rm -rf "$CLONE"
    DOTFILES_REPO="$SANDBOX/no-such-repo" run --separate-stderr dotfiles_root
    assert_failure
    assert_dir_not_exists "$CLONE"
}

@test "dotfiles_root honors the DOTFILES_HOME override" {
    export DOTFILES_HOME="$SANDBOX/custom-dotfiles"
    mkdir -p "$DOTFILES_HOME"
    run dotfiles_root
    assert_success
    assert_output "$SANDBOX/custom-dotfiles"
}

@test "ensure_dotfiles_clone records the clone path in ~/.dotfiles_path" {
    seed_dotfiles_repo "$SANDBOX/dotfiles-seed"
    rm -rf "$CLONE"
    DOTFILES_REPO="$SANDBOX/dotfiles-seed" run --separate-stderr ensure_dotfiles_clone
    assert_success
    assert_file_exists "$HOME/.dotfiles_path"
    assert_equal "$(cat "$HOME/.dotfiles_path")" "$CLONE"
}

@test "ensure_dotfiles_clone warns but succeeds when submodule init fails" {
    # The fixture copy is not a git checkout, so submodule init fails.
    run --separate-stderr ensure_dotfiles_clone
    assert_success
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    assert_equal "$stderr" "WARN: could not init dotfiles submodules in $CLONE"
    assert_file_exists "$HOME/.dotfiles_path"
}

# --- copy_dotfile_file -------------------------------------------------------

@test "copy_dotfile_file copies from the clone and creates parent directories" {
    run copy_dotfile_file home/.vimrc "~/deep/dir/.vimrc"
    assert_success
    assert_files_equal "$HOME/deep/dir/.vimrc" "$CLONE/home/.vimrc"
    assert_link_not_exists "$HOME/deep/dir/.vimrc"
}

@test "copy_dotfile_file never overwrites an existing file" {
    echo "mine" >"$HOME/.vimrc"
    run copy_dotfile_file home/.vimrc "~/.vimrc"
    assert_success
    assert_equal "$(cat "$HOME/.vimrc")" "mine"
}

# --- link_dotfile_file -------------------------------------------------------

@test "link_dotfile_file symlinks from the clone" {
    run link_dotfile_file home/.zshrc "~/.zshrc"
    assert_success
    assert_link_exists "$HOME/.zshrc"
    assert_equal "$(readlink "$HOME/.zshrc")" "$CLONE/home/.zshrc"
}

@test "link_dotfile_file backs up an existing file then links" {
    echo "existing" >"$HOME/.zshrc"
    run link_dotfile_file home/.zshrc "~/.zshrc"
    assert_success
    assert_link_exists "$HOME/.zshrc"
    local backups=("$HOME"/.zshrc.dotfiles-bak-*)
    assert_equal "$(cat "${backups[0]}")" "existing"
}

@test "link_dotfile_file is idempotent for a correct link" {
    ln -s "$CLONE/home/.zshrc" "$HOME/.zshrc"
    run link_dotfile_file home/.zshrc "~/.zshrc"
    assert_success
    assert_equal "$(readlink "$HOME/.zshrc")" "$CLONE/home/.zshrc"
    run compgen -G "$HOME/.zshrc.dotfiles-bak-*"
    assert_failure
}

@test "link_dotfile_file creates parent directories" {
    run link_dotfile_file home/.vimrc "~/.cargo/config.toml"
    assert_success
    assert_link_exists "$HOME/.cargo/config.toml"
}

# --- link_dotfiles_xdg_config_dirs -------------------------------------------

@test "link_dotfiles_xdg_config_dirs symlinks each config/<app> under ~/.config" {
    run link_dotfiles_xdg_config_dirs
    assert_success
    assert_link_exists "$HOME/.config/nvim"
    assert_link_exists "$HOME/.config/tmux"
    assert_equal "$(readlink "$HOME/.config/nvim")" "$CLONE/config/nvim"
    assert_file_exists "$HOME/.config/tmux/tmux.conf"
}

@test "link_dotfiles_xdg_config_dirs skips the opencode and ghostty hybrids" {
    run link_dotfiles_xdg_config_dirs
    assert_success
    assert_not_exists "$HOME/.config/ghostty"
    assert_not_exists "$HOME/.config/opencode"
}

@test "link_dotfiles_xdg_config_dirs honors XDG_CONFIG_HOME" {
    export XDG_CONFIG_HOME="$SANDBOX/xdg"
    run link_dotfiles_xdg_config_dirs
    assert_success
    assert_link_exists "$SANDBOX/xdg/nvim"
    assert_not_exists "$HOME/.config/nvim"
}

@test "link_dotfiles_xdg_config_dirs is idempotent" {
    link_dotfiles_xdg_config_dirs
    run link_dotfiles_xdg_config_dirs
    assert_success
    assert_equal "$(readlink "$HOME/.config/nvim")" "$CLONE/config/nvim"
    run compgen -G "$HOME/.config/*.dotfiles-bak-*"
    assert_failure
}

@test "link_dotfiles_xdg_config_dirs backs up an existing real directory" {
    mkdir -p "$HOME/.config/nvim"
    echo "old" >"$HOME/.config/nvim/init.lua"
    run --separate-stderr link_dotfiles_xdg_config_dirs
    assert_success
    assert_link_exists "$HOME/.config/nvim"
    # shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
    [[ "$stderr" == *"$HOME/.config/nvim exists; moving to $HOME/.config/nvim.dotfiles-bak-"* ]]
    local backups=("$HOME"/.config/nvim.dotfiles-bak-*)
    assert_equal "$(cat "${backups[0]}/init.lua")" "old"
}

@test "link_dotfiles_xdg_config_dirs repoints a symlink that targets somewhere else" {
    mkdir -p "$HOME/.config" "$SANDBOX/elsewhere"
    ln -s "$SANDBOX/elsewhere" "$HOME/.config/nvim"
    run link_dotfiles_xdg_config_dirs
    assert_success
    assert_equal "$(readlink "$HOME/.config/nvim")" "$CLONE/config/nvim"
    assert_dir_exists "$SANDBOX/elsewhere"
}

@test "link_dotfiles_xdg_config_dirs succeeds without a config directory" {
    rm -rf "$CLONE/config"
    run link_dotfiles_xdg_config_dirs
    assert_success
    assert_not_exists "$HOME/.config"
}

# --- link_opencode_hybrid ----------------------------------------------------

@test "link_opencode_hybrid links config entries into a real dir" {
    run link_opencode_hybrid
    assert_success
    assert_dir_exists "$HOME/.config/opencode"
    assert_link_not_exists "$HOME/.config/opencode"
    local name
    for name in AGENTS.md commands opencode.jsonc skills cli.json; do
        assert_link_exists "$HOME/.config/opencode/$name"
        assert_equal "$(readlink "$HOME/.config/opencode/$name")" "$CLONE/config/opencode/$name"
    done
}

@test "link_opencode_hybrid replaces a whole-dir symlink from an earlier layout" {
    mkdir -p "$HOME/.config"
    ln -s "$CLONE/config/opencode" "$HOME/.config/opencode"
    run link_opencode_hybrid
    assert_success
    assert_link_not_exists "$HOME/.config/opencode"
    assert_link_exists "$HOME/.config/opencode/cli.json"
}

@test "link_opencode_hybrid backs up a real entry and keeps runtime files" {
    mkdir -p "$HOME/.config/opencode"
    echo "local" >"$HOME/.config/opencode/cli.json"
    echo "state" >"$HOME/.config/opencode/package.json"
    run link_opencode_hybrid
    assert_success
    assert_link_exists "$HOME/.config/opencode/cli.json"
    assert_file_exists "$HOME/.config/opencode/package.json"
    local backups=("$HOME"/.config/opencode/cli.json.dotfiles-bak-*)
    assert_equal "$(cat "${backups[0]}")" "local"
}

# --- link_ghostty_hybrid -----------------------------------------------------

@test "link_ghostty_hybrid writes a machine-local entry and a themes link" {
    run link_ghostty_hybrid
    assert_success
    assert_dir_exists "$HOME/.config/ghostty"
    assert_link_not_exists "$HOME/.config/ghostty"
    local expected
    expected="$(printf 'config-file = %s\n' \
        "$CLONE/config/ghostty/base.conf" "$CLONE/config/ghostty/linux.conf")"
    assert_equal "$(cat "$HOME/.config/ghostty/config")" "$expected"
    assert_link_exists "$HOME/.config/ghostty/themes"
    assert_equal "$(readlink "$HOME/.config/ghostty/themes")" "$CLONE/config/ghostty/themes"
}

@test "link_ghostty_hybrid replaces a whole-dir symlink from an earlier layout" {
    mkdir -p "$HOME/.config"
    ln -s "$CLONE/config/ghostty" "$HOME/.config/ghostty"
    run link_ghostty_hybrid
    assert_success
    assert_link_not_exists "$HOME/.config/ghostty"
    assert_file_exists "$HOME/.config/ghostty/config"
    assert_not_exists "$CLONE/config/ghostty/config"
}

@test "link_ghostty_hybrid is idempotent" {
    link_ghostty_hybrid
    run link_ghostty_hybrid
    assert_success
    assert_link_exists "$HOME/.config/ghostty/themes"
    run compgen -G "$HOME/.config/ghostty/*.dotfiles-bak-*"
    assert_failure
}

# --- remove_tmux_shim --------------------------------------------------------

@test "remove_tmux_shim backs up a stale ~/.tmux.conf" {
    echo "source-file ~/.config/tmux/tmux.conf" >"$HOME/.tmux.conf"
    run remove_tmux_shim
    assert_success
    assert_not_exists "$HOME/.tmux.conf"
    local backups=("$HOME"/.tmux.conf.dotfiles-bak-*)
    assert_file_exists "${backups[0]}"
}

@test "remove_tmux_shim no-ops without a shim" {
    run remove_tmux_shim
    assert_success
    assert_not_exists "$HOME/.tmux.conf"
    run compgen -G "$HOME/.tmux.conf.dotfiles-bak-*"
    assert_failure
}

# --- install_dotfiles_from_manifest ------------------------------------------

@test "install_dotfiles_from_manifest links link entries and copies file entries" {
    cat >"$SANDBOX/manifest" <<'MANIFEST'
# comment line
    # indented comment

link home/.zshrc ~/.zshrc
file home/.vimrc ~/.vimrc
unknown home/.vimrc ~/ignored
MANIFEST
    run install_dotfiles_from_manifest "$SANDBOX/manifest"
    assert_success
    assert_link_exists "$HOME/.zshrc"
    assert_equal "$(readlink "$HOME/.zshrc")" "$CLONE/home/.zshrc"
    assert_file_exists "$HOME/.vimrc"
    assert_link_not_exists "$HOME/.vimrc"
    assert_not_exists "$HOME/ignored"
}

@test "install_dotfiles_from_manifest reads a last line without a trailing newline" {
    printf 'file home/.vimrc ~/.vimrc' >"$SANDBOX/manifest"
    run install_dotfiles_from_manifest "$SANDBOX/manifest"
    assert_success
    assert_file_exists "$HOME/.vimrc"
}

@test "install_dotfiles_from_manifest fails when an entry fails" {
    rm -rf "$CLONE"
    printf 'link home/.zshrc ~/.zshrc\n' >"$SANDBOX/manifest"
    DOTFILES_REPO="$SANDBOX/no-such-repo" run --separate-stderr install_dotfiles_from_manifest "$SANDBOX/manifest"
    assert_failure
}
