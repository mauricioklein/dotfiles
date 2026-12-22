#!/usr/bin/env bash
# Apply opinionated macOS defaults. Not run by bootstrap: run it on purpose with
# `mise run macos-defaults`. Safe to re-run.
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "✗ Error: macOS only" >&2
  exit 1
fi

echo "Applying macOS defaults..."

# Keyboard: fastest key repeat, shortest delay until repeat (below the slider's
# minimum, which is KeyRepeat 2 / InitialKeyRepeat 15), no auto-correct.
defaults write NSGlobalDomain KeyRepeat -int 1
defaults write NSGlobalDomain InitialKeyRepeat -int 10
defaults write NSGlobalDomain NSAutomaticSpellingCorrectionEnabled -bool false
defaults write NSGlobalDomain NSAutomaticCapitalizationEnabled -bool false
defaults write NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled -bool false
defaults write NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool false

# Dock: always visible, small icons (~20% on the size slider), no recent apps.
defaults write com.apple.dock autohide -bool false
defaults write com.apple.dock tilesize -int 38
defaults write com.apple.dock show-recents -bool false

# Finder: file extensions, path bar, search the current folder by default.
defaults write NSGlobalDomain AppleShowAllExtensions -bool true
defaults write com.apple.finder ShowPathbar -bool true
defaults write com.apple.finder FXDefaultSearchScope -string SCcf

killall Dock Finder >/dev/null 2>&1 || true

echo "  ✓ Applied. Log out and back in for the keyboard settings to take effect."
