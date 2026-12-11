# Agent guide — fedora-setup-scripts

Fedora provisioning scripts under `src/scripts/`: Omarchy-style per-app install/config
scripts, orchestrated by `master.sh`, `run-install.sh`, and `run-config.sh`.
`run-install.sh` accepts `cli` (CLI-only) or `all` (CLI + desktop/native); npm
shortcuts are `npm run install:cli`, `npm run install:all`, `npm run config`, and
`npm run all`. Dotfiles are consumed read-only via `link_dotfiles_xdg_config_dirs` in
`config/dotfiles.sh`, the `opencode`/`ghostty` hybrids, and the manifest's link and
copy entries; all resolve their source with `dotfiles_root`, which ensures a proper
clone of the dotfiles repository at `~/Projects/dotfiles` (cloned on demand from the
canonical URL). `~/.config` symlinks and home-file links/copies must point at that
clone — **never** at a nested copy of the dotfiles files inside this repository.
`run-config.sh` and `master.sh` ensure the dotfiles clone before running config.
Project repositories are cloned into `~/Projects` by `dev/projects.sh`, which
delegates to the existing `git-scripts/clone-all.sh` from `garretpatten/system-scripts`
(bootstrapped on demand) rather than maintaining its own repository list.

## Repository standards

[garretpatten/github-standards](https://github.com/garretpatten/github-standards) is the
**canonical source of truth** for how every `garretpatten` repository must be structured
and maintained: license, security policy, contributing, community files, README
branding, CODEOWNERS, branch protection, pull requests, signed commits, Dependabot,
dependency hygiene, secret hygiene, workflow permissions, action pinning, repository
metadata, CI and quality, and exceptions.

- **Before starting any task**, read the current standards from the source of truth
  rather than from memory or a cached copy — they change over time. The standards index
  is at <https://github.com/garretpatten/github-standards#standards-files>; fetch raw
  files from
  `https://raw.githubusercontent.com/garretpatten/github-standards/master/<standard>.md`
  (via web fetch, `curl`, or `gh api`) and read every standard relevant to the task.
- **While working**, apply the standards to every change: workflows, dependency files,
  community files, repository metadata, and commit practices must conform to the
  standards as they exist at the time of the change.
- **When you detect drift** — this repository lagging behind a standard that changed —
  bring the repository back in line as part of normal work and call it out in your
  summary. If an update would be large or ambiguous, propose it instead of applying it
  silently.
- **Before finishing**, confirm the work satisfies the
  [verification](https://github.com/garretpatten/github-standards/blob/master/verification.md)
  standard and that local checks pass.
- For a full compliance review, use the `github-audit` skill, which audits a repository
  against these standards and reports numbered findings.

## Dotfiles clone

Dotfiles come from the standalone clone of
[garretpatten/dotfiles](https://github.com/garretpatten/dotfiles) at
`~/Projects/dotfiles`; this repository carries no copy of them. Never vendor dotfiles
files here or point a `$HOME` symlink anywhere but the clone.

The tier model: state-free `config/<app>/` dirs are whole-dir symlinks into the clone;
`opencode` and `ghostty` are hybrids (a real `~/.config/<app>/` with per-entry links,
plus a generated Ghostty entry that `config-file`-includes `base.conf` + `linux.conf`);
manifest `link` entries (`.zshrc`, `.zshenv`, `.vimrc`, `.npmrc`,
`.cargo/config.toml`) are symlinks, `file` entries (`.bashrc`, VS Code settings) are
copy-if-missing, and a stale `~/.tmux.conf` shim is backed up so tmux reads
`~/.config/tmux/tmux.conf`. `ensure_dotfiles_clone` also inits the clone's pinned
submodules and records its path in `~/.dotfiles_path` for `home/.zshrc`.

If a dotfiles change is needed, make it in the `dotfiles` repository and push it;
machines pick it up by pulling the clone (links follow it, copy-if-missing files keep
the machine's current copy). Tests model the clone with fixtures at a sandboxed
`~/Projects/dotfiles` and local seed repositories — no network.

## Before you finish

**Do not push until the linters that cover the files you changed pass the way CI runs
them.** The quality-checks workflow lints only the files a PR changes, so a clean
`master` proves nothing about a new commit — CI runs on push and a red PR is the
symptom of a skipped local gate.

Run from the repository root (all of these are what CI runs; install any missing tool
rather than skipping it):

| CI job       | Changed files                                     | Local check                                                                     |
| ------------ | ------------------------------------------------- | ------------------------------------------------------------------------------- |
| ShellCheck   | `*.sh` `*.bash` `*.zsh` `*.bats`, `tests/stubs/*` | `./scripts/check-shellcheck.sh` (diff vs `origin/master`, uses `.shellcheckrc`) |
| shfmt        | `*.sh` `*.bash`                                   | `shfmt -d <files>` — fix with `shfmt -w <files>`                                |
| EditorConfig | everything (except ignores)                       | `ec <files>`                                                                    |
| Prettier     | `*.md` `*.json` `*.yaml` `*.yml`                  | `npx prettier --check <files>`                                                  |
| Markdownlint | `*.md`                                            | `npx markdownlint-cli2 <files>`                                                 |
| Yamllint     | `*.yaml` `*.yml`                                  | `yamllint <files>`                                                              |
| actionlint   | `.github/workflows/*`                             | `actionlint`                                                                    |
| typos        | prose files (`*.md` and similar)                  | `typos <files>`                                                                 |
| jq           | `*.json`                                          | `jq empty <file>`                                                               |

Key points:

- **shfmt reads the root `.editorconfig`** (`indent_style = space`, `indent_size = 4`
  for `*.sh`/`*.bash`/`*.bats`), so it enforces the repo's 4-space shell style instead
  of its tab default — same convention as `ubuntu-setup-scripts`, `arch-setup-scripts`,
  and `debian-setup-scripts`. Run `shfmt -d` with the repo checked out as a whole so the
  `.editorconfig` is picked up; never hand-fix shfmt findings, run `shfmt -w`.
- Prettier must be run on explicit file paths (or with `--check <files>`); it has no
  parser for shell files and errors out if pointed at them directly.
- Missing tools: `shfmt`/`actionlint` via `go install` or their release tarballs,
  `ec` and `typos` from their GitHub release tarballs.

To lint the full shell tree at once:

```bash
find src scripts tests -type f \( -name '*.sh' -o -name '*.bash' -o -name '*.bats' \) \
  -print0 | xargs -0 shfmt -d
./scripts/check-shellcheck.sh
```

### ShellCheck conventions

- Leaf scripts under `install/` and `config/` should be plain commands; avoid
  `source utils.sh` and wrapper functions.
- Orchestrators (`master.sh`, `*/all.sh`) source `lib/env.sh`, `lib/run.sh`, and
  `# shellcheck source=...` for any other `lib/*.sh` they use.
- Do not use `A && B || C` for conditional execution (CI reports **SC2015**). Use
  `if` / `then` / `fi` instead.
- `|| true` on a single command is fine for best-effort provisioning.

### Other CI linters

CI runs Prettier, markdownlint-cli2 (`QC_MARKDOWNLINT_VERSION`), yamllint, EditorConfig,
typos, actionlint, and jq on the files a PR changes — see the table above for local
equivalents. Run them whenever you touch those file types:

```bash
npm ci  # installs the local Prettier + markdownlint-cli2
npx prettier --check $(git diff --name-only origin/master)
npx markdownlint-cli2 "**/*.md" "!node_modules/**"
yamllint $(git ls-files '*.yaml' '*.yml')  # never run yamllint on "." — it scans node_modules
actionlint
```

### Unit tests

`tests/lib/<name>.bats` unit-tests the sourced helpers in `src/scripts/lib/<name>.sh` (plus
`scripts/lib/validate-common.sh` and `scripts/check-shellcheck.sh`), staged composition tests for
the orchestrators (`composition.bats`), and data-file lints over the real manifests
(`data-files.bats`), with [bats-core](https://github.com/bats-core/bats-core),
bats-support, bats-assert, and bats-file. Run `bats --recursive tests/` (or `npm test`; see README
"Testing").
`tests/helpers/setup.bash` gives each test a sandbox `HOME`/`TEMP_DIR`/`PROJECT_ROOT` and
puts `tests/stubs/` (fake `sudo`, `dnf`, `rpm`, `curl`, `flatpak`, ...) first on `PATH`; tests
must never touch the network or the host. When you change a `lib/*.sh` helper, update or add
its tests. Leaf installers under `install/` stay covered by the container jobs only.

### Test workflow

`.github/workflows/test-runner.yaml` starts with a `changes` job that diffs against the base and
gates the test jobs on setup-affecting paths (`src/**`, `tests/**`, `scripts/**`, the workflow, and
its composite action) — docs-only changes skip every test job, and a failed detect fail-opens to
running everything. It then runs a fast `unit-tests` job (ubuntu-latest: ShellCheck on `tests/`,
then `bats --recursive tests/`) and three jobs on `fedora:latest`:

- `test-cli`: `run-install.sh cli` → `scripts/validate-installs-cli.sh`
- `test-config`: `run-config.sh` → `scripts/validate-config-only.sh`
- `test-master`: `master.sh` → `scripts/validate.sh` (full installs + config)

Rapid pushes to the same ref cancel the superseded run (`concurrency` with `cancel-in-progress`), and
the container jobs share `.github/actions/fedora-ci-prerequisites` (dnf prerequisites + chmod
preamble). `test-full` folded into `test-master` (its scenario is a subset of master's); the `CI`
ruleset's required checks were updated in lockstep. Skipped jobs report "skipped", which counts as
success for required status checks, so docs-only PRs stay mergeable.

GNOME gsettings scripts no-op without an active GNOME session.

## Layout

| Path                                                        | Role                                                                |
| ----------------------------------------------------------- | ------------------------------------------------------------------- |
| `src/scripts/lib/env.sh`                                    | `PROJECT_ROOT`, `TEMP_DIR`                                          |
| `src/scripts/lib/run.sh`                                    | `run_script` helper (forwards extra args)                           |
| `src/scripts/lib/gnome-session.sh`                          | Skip GNOME config when not on GNOME                                 |
| `src/scripts/lib/zsh-login.sh`                              | `.zshrc` pass-cli guard for provisioning                            |
| `src/scripts/lib/dotfiles-install.sh`                       | `dotfiles_root`, clone ensure, config linkers and hybrids           |
| `src/scripts/lib/projects.sh`                               | `run_clone_all` (delegates to system-scripts)                       |
| `src/scripts/lib/dnf-packages.sh`                           | `install_dnf_packages_from_file` helper                             |
| `src/scripts/lib/dnf-repo-add.sh`                           | RPM repository/key helpers                                          |
| `src/scripts/lib/flatpak-install.sh`                        | Flatpak app install helpers                                         |
| `tests/lib/*.bats`                                          | bats tests for lib helpers, validators, composition, and data files |
| `src/scripts/install/all.sh`                                | Full install orchestrator (`--cli` for CLI-only)                    |
| `src/scripts/install/cli.sh`                                | Wrapper that runs `install/all.sh --cli`                            |
| `src/scripts/install/packages/*.packages`                   | DNF package lists (one per line)                                    |
| `src/scripts/install/packages/third-party-cli.packages`     | Docker/NodeSource packages for CLI install                          |
| `src/scripts/install/packages/third-party-desktop.packages` | Brave/appindicator packages for full install                        |
| `src/scripts/install/apps/pass-cli.sh`                      | Proton Pass CLI binary install                                      |
| `src/scripts/install/`                                      | `packages/`, `apps/`, `dev/`, `shell/`, `post-install/`             |
| `src/scripts/config/<category>/`                            | Dotfiles/GNOME/system config + `all.sh`                             |
| `scripts/lib/validate-installs-sections.sh`                 | Shared install validation sections                                  |
| `scripts/lib/validate-config-sections.sh`                   | Shared config validation sections                                   |
| `scripts/validate-installs-cli.sh`                          | Validate CLI-only install outcomes                                  |
| `scripts/validate-installs.sh`                              | Validate full install outcomes                                      |
| `scripts/validate-config-only.sh`                           | Validate config-only outcomes                                       |
| `scripts/validate-config.sh`                                | Validate config after full install/master                           |
| `scripts/validate.sh`                                       | Validate installs + config after master                             |

## Product and safety constraints

- Fedora defaults to **firewalld** — `config/security/ufw-rules.sh` disables it before
  **UFW** to match the Ubuntu playbook; verify this aligns with deployments (servers/Kubernetes
  hosts may need divergence).
- **Night Light vs Redshift** conflict remains documented in `README.md`.
- Downloads should continue to funnel through signed/vendor RPM repos or `curl -fsSL`.
- Secrets never belong in-repo; prefer `~/.local_extras`.

## Making changes

| Task                      | Preferred edit                                                          |
| ------------------------- | ----------------------------------------------------------------------- |
| Packages/repos/installers | Matching `install/<category>/<app>.sh` or `install/packages/*.packages` |
| GNOME / timers / sysctl   | `config/system/gnome-gsettings.sh`, `config/system/system-policy.sh`    |
| Firewall                  | `config/security/ufw-rules.sh` plus `install/packages/base.packages`    |
| Dotfile parity            | `config/dev/all.sh`, `config/shell/all.sh`, `config/dotfiles.manifest`  |
| Shared helpers            | `src/scripts/lib/*.sh`                                                  |

## Commits and PRs

Only commit when the user asks explicitly. Mention manual QA on Fedora Workstation when
altering `gsettings`, `firewalld`, COPR repos, or Proton tooling.

## GitHub Actions

Whenever a GitHub workflow is added, all GitHub Action pins in that workflow
should be updated to point to the full-length commit SHA of the most recent
release.

## License

MIT — see [LICENSE](./LICENSE).
