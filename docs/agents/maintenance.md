# Maintenance

## Preview, apply, verify

For normal maintenance:

```bash
mise run update --preview
# review the output and approve the intended changes
mise run update
mise run check
git diff -- mise.toml catalog.toml scripts tests zsh git README.md AGENTS.md docs/agents
```

`mise run check` is read-only. `mise run repair` applies the declared setup,
removes redundant canonical repo source lines, regenerates ignored artifacts,
and checks the result. It does not rewrite other host rc content. Use `mise bootstrap
--dry-run` or the narrower dotfiles dry-run when investigating before repair.
Do not use `--force-dotfiles` for routine work: it can overwrite unmanaged
files. Do not combine routine updates with `git pull`, package import, pruning,
or mise self-update.

## Version policy

The two-day `minimum_release_age` in `mise.toml` is the release hold for
mise-managed updates. `mise run update --preview` shows:

- `mise upgrade --dry-run` for updates within current selectors;
- `mise outdated --bump` for candidates outside those selectors;
- bootstrap package upgrades;
- prunable installed versions; and
- Homebrew formulae that could be imported, without writing the config.

Both modes live in `scripts/update.sh`. `mise run update` upgrades only within
declared selectors, prunes tool versions no config selects, upgrades declared
bootstrap packages, regenerates integrations, and runs the check. It does not
rewrite `mise.toml`. Review any explicit change to a Node/Python constraint or
exact Java selector as a compatibility decision before applying it. Updating
mise itself is a separate, approved maintenance step.

## Extra Homebrew upgrades

Preview with `brew upgrade -g --dry-run`. After reviewing and approving the
changes, `mise run brew:upgrade:unmanaged` runs `brew upgrade -g && brew cleanup`.
This task and `skills-update` are hidden from `mise tasks`, as are the internal
`bootstrap` and `test` tasks; `mise tasks --hidden` lists them.
Cleanup runs only after a successful upgrade and removes old Homebrew versions
and stale downloads, not arbitrary untracked files. This handles Homebrew-owned
casks that mise leaves unchanged, as well as packages not tracked by mise.

Despite the task name, this upgrades all installed Homebrew packages, including
those declared in mise and self-updating casks; it does not filter by mise
ownership or enforce mise's minimum release age. Keep it separate from the
normal update flow and verify release ages against the applicable policy
before approving upgrades.

## Tools and configuration

To add a tool, first decide where it belongs. Put it under `[tools]` (or
`[bootstrap.packages]`) in `mise.toml` only when the shell config or scripts
need it on every machine. Otherwise add it to a group in `catalog.toml` with a
plain string selector. Then run the preview and `mise run repair` or the
approved update flow. On every other machine, the next `./bootstrap.sh` or
`mise run repair` in a terminal asks whether to install new catalog entries;
without a terminal they stay undecided, and `mise run check` warns about them.
`mise run select` reviews every optional entry again. Add a `[dotfiles]` entry only
when the configuration is shared, safe to keep in Git, and demonstrably
consumed by the tool. Keep credentials, tokens, and host-specific settings in
unmanaged local files.

When a tool has shell integration, update `scripts/generate-caches.sh` and its
Zsh plugin together. Run the generator after changing the tool or integration;
its output and Zsh bytecode remain ignored. A tool with no tracked config needs
no new documentation inventory: `mise.toml` plus `catalog.toml` is the
inventory.

To remove a tool, remove its selector and any tracked config or alias that
requires it, preview the result, then prune only after approval. The selector
reports catalog entries that were removed or deselected but does not uninstall
them. The `mise prune -y` step of `mise run update` does remove tool versions no
config selects any more, so deselected or removed catalog tools are uninstalled
on the next approved update; `mise run update --preview` lists them. Homebrew
packages are removed only by an explicit `mise bootstrap packages prune`.
`mise run update` refuses to run while the machine config is missing or stale,
so a machine that has not run the selector yet cannot prune its optional tools. Removing a
config should include a deliberate check for the tool's live
`~/.config/<tool>` target; never copy arbitrary home files into the repo.

## Safe discovery and cadence

- `git status --short --untracked-files=all` finds new files created inside
  linked repository directories.
- `mise bootstrap status --missing` and dotfile diff show managed drift.
- `mise bootstrap packages import --manager brew --dry-run --path mise.toml`
  previews requested Homebrew formulae without importing them.
- For a new tool, deliberately check its documented `~/.config/<tool>` path;
  never scan all of `$HOME`.
- Do not auto-import packages, copy unknown files, add a watcher, or create a
  scheduled updater.

Run the preview monthly or when setup changes. A light on-demand cadence is
preferred to cron or scheduled dependency pull requests.
