# Dotfiles

A small, mise-powered dotfiles setup for macOS. It manages shell configuration,
shared Git/editor settings, CLI tools, and generated shell integrations. The
checkout can live anywhere.

## Setup

Prerequisites: Git and a terminal. `bootstrap.sh` installs mise when needed;
mise installs the declared tools and bootstrap packages.

```bash
git clone <your-repo-url> ~/dotfiles
cd ~/dotfiles
./bootstrap.sh
```

The first run asks which optional tools and apps from `catalog.toml` to install
on this machine, one screen per group (`a`/`n` select all or none on a screen).
`./bootstrap.sh --all` or `--none` skips the questions. Rerunning it later, or
running `mise run repair`, asks in a terminal only about entries added to the
catalog since; without a terminal, new entries stay uninstalled until you
choose them. The choices live in host files outside the repository.

The bootstrap preserves an existing Git identity in the private
`~/.gitconfig.local` file. It does not put identity values in the repository.

## Daily commands

```bash
mise run check             # read-only health check
mise run repair            # apply declared state and regenerate artifacts
mise run select            # review this machine's optional tools
mise run update --preview  # preview eligible updates
mise run update            # apply approved policy-safe updates
exec zsh
/usr/bin/time -p zsh -i -c exit
```

Run `mise run update --preview` before `mise run update`. Updates respect the
2-day release hold in `mise.toml`; changing an exact or major selector is a
separate reviewed edit.

Occasional maintenance tasks are hidden from `mise tasks`; list them with
`mise tasks --hidden`:

```bash
mise run skills-update           # update agent skills and Pi extensions
mise run brew:upgrade:unmanaged  # upgrade every Homebrew package
```

For Homebrew-owned packages that mise leaves unchanged, and packages not
tracked by mise, preview with `brew upgrade -g --dry-run`; the upgrade task runs
`brew upgrade -g && brew cleanup`. Cleanup removes old Homebrew versions and
stale downloads, not arbitrary untracked files, and runs only if the upgrade
succeeds. It covers **all installed Homebrew packages**, including
self-updating casks and packages declared in mise; it does not filter out
mise-tracked packages or apply mise's release hold. Review the preview before
applying upgrades.

## Customization

- Shared changes belong in tracked files under `zsh/`, `git/`, `vim/`,
  `starship/`, or `config/`.
- Tools every machine needs go in `mise.toml`; optional ones go in a
  `catalog.toml` group so each machine can choose them.
- Machine-only shell settings belong in `~/.zshenv.local` or `~/.zshrc.local`.
- Git identity and private Git settings belong in `~/.gitconfig.local`.
- GitHub CLI auth state (`config/gh/hosts.yml`), environment files, and local
  overrides are ignored. Never force-add them to Git.

Shared whole-file configs are symlinked, so editing a live linked file edits the
repository immediately. Shell rc files are different: mise owns only marked
source blocks in `~/.zshenv` and `~/.zshrc`; surrounding host content remains
local. Caches and Zsh bytecode are generated and ignored.

## Recovery

```bash
mise bootstrap status --missing
mise bootstrap dotfiles diff
mise run repair
./scripts/generate-caches.sh
```

Do not use force-apply to overwrite an unmanaged host file. `mise run repair`
removes only redundant canonical repo source lines; it reports any other rc
drift without editing it.

## Herdr

Herdr is an optional catalog entry. Its config is linked at
`~/.config/herdr/config.toml` on every machine; the default prefix is `Ctrl-Space`. On macOS,
disable these shortcuts in **System Settings → Keyboard → Keyboard Shortcuts**
so they don't intercept Herdr bindings:

- **Input Sources → Select the previous input source** (`Ctrl-Space`)

The tracked config contains the complete binding reference.

AI agents should start with [`AGENTS.md`](AGENTS.md), then read the focused
architecture, troubleshooting, or maintenance document under `docs/agents/`.
