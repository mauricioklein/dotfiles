#!/usr/bin/env bash
# Apply policy-safe updates, or only show them with --preview.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"

usage() {
  cat <<'EOF'
Usage: update.sh [--preview]

Upgrade mise tools within their selectors, prune unused tool versions, upgrade
declared bootstrap packages, regenerate shell integrations, and run the check.

  --preview  only show tool, package, prune, and unmanaged package changes
  -h, --help show this help
EOF
}

# Read-only: keep going when a step fails so the whole picture shows.
preview() {
  ./scripts/select-tools.sh --check || true
  printf '\n'
  mise upgrade --dry-run || true
  printf '\n'
  mise outdated --bump || true
  printf '\n'
  mise bootstrap packages upgrade --dry-run || true
  printf '\n'
  mise prune --dry-run || true
  printf '\n'
  mise bootstrap packages import --manager brew --dry-run --path mise.toml || true
  printf '\n%s\n' 'Some formulae above may be optional entries from catalog.toml; add new ones to catalog.toml unless every machine needs them.'
}

apply() {
  local selection_status=0
  # mise prune removes tools no config selects: refuse to run while the
  # machine config is missing or stale, or it would prune optional tools.
  ./scripts/select-tools.sh --check > /dev/null || selection_status=$?
  if ((selection_status != 0 && selection_status != 3)); then
    echo "✗ machine config is missing or stale; run ./bootstrap.sh before updating" >&2
    exit 1
  fi
  mise upgrade
  mise prune -y
  mise bootstrap packages upgrade
  ./scripts/generate-caches.sh
  mise run check
}

case "${1:-}" in
  '') apply ;;
  --preview) preview ;;
  -h | --help) usage ;;
  *) usage >&2; exit 2 ;;
esac
