#!/usr/bin/env bash
# Choose which optional catalog entries this machine installs.
#
# Reads the repo's catalog.toml (via mise), remembers each decision in a
# host-local state file, and writes a machine-local mise config fragment that
# mise merges with the shared mise.toml. Compatible with macOS bash 3.2.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
CATALOG="${DOTFILES_CATALOG:-$ROOT/catalog.toml}"
CORE_CONFIG="${DOTFILES_CORE_CONFIG:-$ROOT/mise.toml}"
MACHINE_CONFIG="${DOTFILES_MACHINE_CONFIG:-${MISE_CONFIG_DIR:-$HOME/.config/mise}/conf.d/machine.toml}"
STATE_FILE="${DOTFILES_SELECTION_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/selection}"

usage() {
  cat <<'EOF'
Usage: select-tools.sh [--all | --none | --reconfigure | --check]

Choose the optional tools and packages from catalog.toml for this machine and
write the machine-local mise config. In a terminal, the first run walks every
catalog group; later runs ask only about entries added to the catalog since.

  --all          select every catalog entry
  --none         deselect every catalog entry
  --reconfigure  review every entry again, starting from the current choices
  --check        only verify; exit 0 in sync, 1 missing or stale,
                 3 in sync but with undecided entries, 2 on errors
  -h, --help     show this help

Without a terminal and without flags, recorded choices are kept and new
catalog entries stay undecided (not installed).
EOF
}

# Exit 2 so --check callers can tell errors from a stale machine config (1).
die() {
  printf '✗ Error: %s\n' "$1" >&2
  exit 2
}

unquote() {
  local value="$1"
  case "$value" in
    \"*\") value="${value#\"}"; value="${value%\"}" ;;
    \'*\') value="${value#\'}"; value="${value%\'}" ;;
  esac
  printf '%s' "$value"
}

# ── Catalog ──────────────────────────────────────────────────────────────────
# Parallel arrays: bash 3.2 has no associative arrays.
GROUP_TITLE=()
ENTRY_GROUP=()    # index into GROUP_TITLE
ENTRY_SECTION=()  # tools | packages
ENTRY_NAME=()     # unquoted TOML key, e.g. npm:@openai/codex
ENTRY_LINE=()     # full `key = value` line, as mise prints it
ENTRY_SELECTED=() # 1 when selected
ENTRY_KNOWN=()    # 1 when this machine has a recorded decision
ENTRY_WAS_ON=()   # 1 when the recorded decision was "on"
ENTRY_SHOW=()     # 1 when the menu asks about this entry

# Print `<section> <name>` for each [tools] and [bootstrap.packages] entry of
# the core config, one per line.
core_entries() {
  local section table line
  [[ -f "$CORE_CONFIG" ]] || return 0
  for section in tools packages; do
    table=tools
    [[ "$section" == packages ]] && table=bootstrap.packages
    while IFS= read -r line; do
      [[ "$line" == *' = '* ]] && printf '%s %s\n' "$section" "$(unquote "${line%% = *}")"
    done <<EOF
$(mise config get -f "$CORE_CONFIG" "$table" 2>/dev/null || true)
EOF
  done
  return 0
}

# `mise config get` validates the TOML and prints it normalized: no comments,
# one `key = value` per line, and one header per table. A group without a
# title prints only its `[name.tools]` or `[name.packages]` header.
load_catalog() {
  local raw line header group current="" section="" name seen core
  [[ -f "$CATALOG" ]] || die "catalog not found: $CATALOG"
  command -v mise >/dev/null 2>&1 || die "mise is required to read $CATALOG"
  raw="$(mise config get -f "$CATALOG" groups 2>/dev/null)" ||
    die "cannot read [groups] from $CATALOG"
  core=$'\n'"$(core_entries)"$'\n'
  seen=$'\n'

  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if [[ "$line" == \[*\] ]]; then
      header="${line#[}"
      header="${header%]}"
      group="${header%%.*}"
      if [[ "$group" != "$current" ]]; then
        GROUP_TITLE[${#GROUP_TITLE[@]}]="$group"
        current="$group"
      fi
      case "$header" in
        "$group") section="" ;;
        "$group.tools" | "$group.packages") section="${header#"$group".}" ;;
        *) die "unsupported catalog table [groups.$header]; use plain string selectors" ;;
      esac
      continue
    fi
    if [[ -z "$section" ]]; then
      [[ "${line%% = *}" == title ]] &&
        GROUP_TITLE[${#GROUP_TITLE[@]} - 1]="$(unquote "${line#* = }")"
      continue
    fi
    name="$(unquote "${line%% = *}")"
    [[ "$seen" != *$'\n'"$section $name"$'\n'* ]] ||
      die "$name is listed more than once in $CATALOG"
    [[ "$core" != *$'\n'"$section $name"$'\n'* ]] ||
      die "$name is already a core entry in $CORE_CONFIG; remove it from $CATALOG"
    seen="$seen$section $name"$'\n'
    ENTRY_GROUP[${#ENTRY_GROUP[@]}]=$((${#GROUP_TITLE[@]} - 1))
    ENTRY_SECTION[${#ENTRY_SECTION[@]}]="$section"
    ENTRY_NAME[${#ENTRY_NAME[@]}]="$name"
    ENTRY_LINE[${#ENTRY_LINE[@]}]="$line"
    ENTRY_SELECTED[${#ENTRY_SELECTED[@]}]=0
    ENTRY_KNOWN[${#ENTRY_KNOWN[@]}]=0
    ENTRY_WAS_ON[${#ENTRY_WAS_ON[@]}]=0
    ENTRY_SHOW[${#ENTRY_SHOW[@]}]=0
  done <<EOF
$raw
EOF
}

find_entry() {
  local section="$1" name="$2" i
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    if [[ "${ENTRY_SECTION[i]}" == "$section" && "${ENTRY_NAME[i]}" == "$name" ]]; then
      printf '%s' "$i"
      return 0
    fi
  done
  return 1
}

select_all() {
  local value="$1" i
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    ENTRY_SELECTED[i]=$value
    ENTRY_KNOWN[i]=1
  done
}

# ── Selection state ──────────────────────────────────────────────────────────
# One line per decision: `on|off <tools|packages> <name>`.
STALE_NAMES=()

load_state() {
  local decision section name i
  [[ -f "$STATE_FILE" ]] || return 0
  while read -r decision section name; do
    [[ -n "$name" ]] || continue
    name="$(unquote "$name")"
    if i="$(find_entry "$section" "$name")"; then
      ENTRY_KNOWN[i]=1
      if [[ "$decision" == on ]]; then
        ENTRY_SELECTED[i]=1
        ENTRY_WAS_ON[i]=1
      fi
    elif [[ "$decision" == on ]]; then
      STALE_NAMES[${#STALE_NAMES[@]}]="$name"
    fi
  done < "$STATE_FILE"
}

render_state() {
  local i decision
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_KNOWN[i]}" == 1 ]] || continue
    decision=off
    [[ "${ENTRY_SELECTED[i]}" == 1 ]] && decision=on
    printf '%s %s %s\n' "$decision" "${ENTRY_SECTION[i]}" "${ENTRY_NAME[i]}"
  done
}

undecided_count() {
  local i count=0
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_KNOWN[i]}" == 1 ]] || count=$((count + 1))
  done
  printf '%s' "$count"
}

# npm: tools run on the mise-managed node; keep node when any is selected.
DEPENDENCY_NODE=-1
DEPENDENCY_NOTE=""

apply_dependencies() {
  local i node=-1 needs_node=0
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_SECTION[i]}" == tools ]] || continue
    [[ "${ENTRY_NAME[i]}" == node ]] && node=$i
    [[ "${ENTRY_SELECTED[i]}" == 1 && "${ENTRY_NAME[i]}" == npm:* ]] && needs_node=1
  done
  if ((needs_node && node >= 0)) && [[ "${ENTRY_SELECTED[node]}" == 0 ]]; then
    ENTRY_SELECTED[node]=1
    ENTRY_KNOWN[node]=1
    DEPENDENCY_NODE=$node
    DEPENDENCY_NOTE='node was selected because npm: tools need it'
  fi
  return 0
}

# Undo apply_dependencies when the user goes back to change their choices.
drop_dependencies() {
  ((DEPENDENCY_NODE >= 0)) && ENTRY_SELECTED[DEPENDENCY_NODE]=0
  DEPENDENCY_NODE=-1
  DEPENDENCY_NOTE=""
}

# ── Interactive menu ─────────────────────────────────────────────────────────
BOLD=$'\033[1m'
DIM=$'\033[2m'
CYAN=$'\033[36m'
RESET=$'\033[0m'
SCREEN_GROUP=() # group index per screen
SCREEN_ITEMS=() # entry indexes on the current screen
PRESSED=""

clear_screen() {
  printf '\033[H\033[2J'
}

load_screen_items() {
  local g="${SCREEN_GROUP[$1]}" i
  SCREEN_ITEMS=()
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_GROUP[i]}" == "$g" && "${ENTRY_SHOW[i]}" == 1 ]] && SCREEN_ITEMS[${#SCREEN_ITEMS[@]}]=$i
  done
  return 0
}

read_key() {
  local k rest=""
  IFS= read -rsn1 k || { PRESSED=quit; return 0; }
  case "$k" in
    $'\e')
      IFS= read -rsn2 -t 1 rest || true
      case "$rest" in
        '[A') PRESSED=up ;;
        '[B') PRESSED=down ;;
        *) PRESSED=other ;;
      esac
      ;;
    '') PRESSED=enter ;;
    ' ') PRESSED=toggle ;;
    k) PRESSED=up ;;
    j) PRESSED=down ;;
    a | A) PRESSED=all ;;
    n | N) PRESSED=none ;;
    b | B) PRESSED=back ;;
    q | Q) PRESSED=quit ;;
    *) PRESSED=other ;;
  esac
}

draw_header() {
  clear_screen
  printf '%s\n\n' "${DIM} Dotfiles setup · step $1 of $2${RESET}"
}

draw_screen() {
  local s="$1" cursor="$2" total="$3" n i selected=0 mark title
  load_screen_items "$s"
  title="${GROUP_TITLE[${SCREEN_GROUP[s]}]}"
  [[ "$ASK_ALL" == 1 ]] || title="New in the catalog: $title"
  for i in "${SCREEN_ITEMS[@]}"; do
    [[ "${ENTRY_SELECTED[i]}" == 1 ]] && selected=$((selected + 1))
  done
  draw_header "$((s + 1))" "$total"
  printf '%s\n\n' " ${BOLD}${title}${RESET} ${DIM}(${selected}/${#SCREEN_ITEMS[@]} selected)${RESET}"
  for ((n = 0; n < ${#SCREEN_ITEMS[@]}; n++)); do
    i="${SCREEN_ITEMS[n]}"
    mark=' '
    [[ "${ENTRY_SELECTED[i]}" == 1 ]] && mark='x'
    if ((n == cursor)); then
      printf ' %s\n' "${CYAN}> [${mark}] ${ENTRY_NAME[i]}${RESET}"
    else
      printf ' %s\n' "  [${mark}] ${ENTRY_NAME[i]}"
    fi
  done
  printf '\n%s\n' "${DIM} ↑/↓ move · space toggle · a all · n none · enter next · b back · q quit${RESET}"
}

draw_summary() {
  local total="$1" i added=0 kept=0
  draw_header "$total" "$total"
  printf '%s\n\n' " ${BOLD}Summary${RESET}"
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    if [[ "${ENTRY_SELECTED[i]}" == 1 && "${ENTRY_WAS_ON[i]}" == 0 ]]; then
      ((added++ == 0)) && printf ' %s\n' 'Will install:'
      printf '   + %s\n' "${ENTRY_NAME[i]}"
    fi
    [[ "${ENTRY_SELECTED[i]}" == 1 && "${ENTRY_WAS_ON[i]}" == 1 ]] && kept=$((kept + 1))
  done
  print_dropped '   - ' 'Will drop from the config:' || ((added)) ||
    printf ' %s\n' 'No changes to the current selection.'
  ((kept)) && printf ' %s\n' "Keeping $kept entries selected before."
  [[ -z "$DEPENDENCY_NOTE" ]] || printf ' %s\n' "Note: $DEPENDENCY_NOTE."
  printf '\n%s\n' "${DIM} enter apply · b back · q quit without changes${RESET}"
}

# Returns 1 when the user quits.
run_menu() {
  local s=0 cursor=0 total i n value
  total=$((${#SCREEN_GROUP[@]} + 1))
  printf '\033[?25l'
  while :; do
    if ((s == total - 1)); then
      apply_dependencies
      draw_summary "$total"
      read_key
      case "$PRESSED" in
        enter) break ;;
        back) drop_dependencies; s=$((s - 1)); cursor=0 ;;
        quit) return 1 ;;
      esac
      continue
    fi
    draw_screen "$s" "$cursor" "$total"
    n=${#SCREEN_ITEMS[@]}
    read_key
    case "$PRESSED" in
      up) ((cursor > 0)) && cursor=$((cursor - 1)) ;;
      down) ((cursor < n - 1)) && cursor=$((cursor + 1)) ;;
      toggle)
        i="${SCREEN_ITEMS[cursor]}"
        ENTRY_SELECTED[i]=$((1 - ENTRY_SELECTED[i]))
        ;;
      all | none)
        value=0
        [[ "$PRESSED" == all ]] && value=1
        for i in "${SCREEN_ITEMS[@]}"; do ENTRY_SELECTED[i]=$value; done
        ;;
      enter) s=$((s + 1)); cursor=0 ;;
      back) ((s > 0)) && s=$((s - 1)); cursor=0 ;;
      quit) return 1 ;;
    esac
  done
  clear_screen
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_SHOW[i]}" == 1 ]] && ENTRY_KNOWN[i]=1
  done
  return 0
}

restore_terminal() {
  printf '\033[?25h'
}

# ── Output ───────────────────────────────────────────────────────────────────
print_selected_lines() {
  local section="$1" i
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_SECTION[i]}" == "$section" && "${ENTRY_SELECTED[i]}" == 1 ]] && printf '%s\n' "${ENTRY_LINE[i]}"
  done
  return 0
}

render_machine_config() {
  printf '%s\n' \
    '# Generated by ~/.dotfiles/scripts/select-tools.sh from catalog.toml.' \
    '# Do not edit: rerun ~/.dotfiles/bootstrap.sh or `mise run select` instead.' \
    '' '[tools]'
  print_selected_lines tools
  printf '\n%s\n' '[bootstrap.packages]'
  print_selected_lines packages
}

# Replace a file atomically, creating its directory first.
write_atomic() {
  local target="$1" tmp
  mkdir -p "$(dirname "$target")"
  tmp="$(mktemp "$target.XXXXXX")"
  cat > "$tmp"
  mv "$tmp" "$target"
}

report_undecided() {
  local i
  [[ "$(undecided_count)" -gt 0 ]] || return 0
  printf '  ⚠ %s\n' 'catalog entries not chosen on this machine yet (not installed):'
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_KNOWN[i]}" == 1 ]] || printf '      %s\n' "${ENTRY_NAME[i]}"
  done
  printf '    %s\n' 'Choose them with: mise run select'
}

# Print entries that were selected before and are not now, under a heading.
# Returns 1 when there are none.
print_dropped() {
  local prefix="$1" heading="$2" i dropped=0
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_WAS_ON[i]}" == 1 && "${ENTRY_SELECTED[i]}" == 0 ]] || continue
    ((dropped++ == 0)) && printf ' %s\n' "$heading"
    printf '%s%s\n' "$prefix" "${ENTRY_NAME[i]}"
  done
  ((dropped))
}

# Dropped entries stay installed until something prunes them.
report_dropped() {
  local dropped=0 name
  print_dropped '      ' ' - deselected on this machine:' && dropped=1
  if ((${#STALE_NAMES[@]})); then
    printf '  - %s\n' 'no longer in the catalog:'
    for name in "${STALE_NAMES[@]}"; do
      printf '      %s\n' "$name"
    done
    dropped=1
  fi
  ((dropped)) || return 0
  printf '    %s\n' \
    'They are still installed. `mise run update` prunes dropped tools; preview with:' \
    '      mise prune --dry-run' \
    '      mise bootstrap packages prune --dry-run'
}

report_written() {
  local i tools=0 packages=0
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    [[ "${ENTRY_SELECTED[i]}" == 1 ]] || continue
    if [[ "${ENTRY_SECTION[i]}" == tools ]]; then
      tools=$((tools + 1))
    else
      packages=$((packages + 1))
    fi
  done
  printf '  ✓ %s\n' "$MACHINE_CONFIG: $tools optional tools, $packages optional packages"
  [[ -z "$DEPENDENCY_NOTE" ]] || printf '  - %s\n' "$DEPENDENCY_NOTE"
  # bootstrap.sh applies the config itself right after selecting.
  [[ -n "${DOTFILES_BOOTSTRAP:-}" ]] || printf '    %s\n' 'Install the selection with: mise run repair'
}

# ── Main ─────────────────────────────────────────────────────────────────────
MODE=""
while (($#)); do
  case "$1" in
    --all | --none | --reconfigure | --check)
      [[ -z "$MODE" ]] || die "choose only one of --all, --none, --reconfigure, --check"
      MODE="${1#--}"
      ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done

load_catalog
load_state

if [[ "$MODE" == check ]]; then
  if [[ ! -f "$MACHINE_CONFIG" ]]; then
    printf '  ✗ machine config is missing: %s\n' "$MACHINE_CONFIG"
    exit 1
  fi
  if [[ "$(render_machine_config)" != "$(cat "$MACHINE_CONFIG")" ]]; then
    printf '  ✗ machine config is out of date with the catalog: %s\n' "$MACHINE_CONFIG"
    exit 1
  fi
  if [[ "$(undecided_count)" -gt 0 ]]; then
    report_undecided
    exit 3
  fi
  exit 0
fi

if [[ "$MODE" == all ]]; then
  select_all 1
elif [[ "$MODE" == none ]]; then
  select_all 0
elif [[ -t 0 && -t 1 ]]; then
  # Ask about everything on the first run (no decision recorded yet) or when
  # reconfiguring; otherwise only about undecided entries, pre-selected.
  ASK_ALL=0
  [[ "$MODE" == reconfigure || -z "$(render_state)" ]] && ASK_ALL=1
  for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
    if [[ "$ASK_ALL" == 1 || "${ENTRY_KNOWN[i]}" == 0 ]]; then
      ENTRY_SHOW[i]=1
      [[ "${ENTRY_KNOWN[i]}" == 1 ]] || ENTRY_SELECTED[i]=1
    fi
  done
  for ((g = 0; g < ${#GROUP_TITLE[@]}; g++)); do
    for ((i = 0; i < ${#ENTRY_NAME[@]}; i++)); do
      if [[ "${ENTRY_GROUP[i]}" == "$g" && "${ENTRY_SHOW[i]}" == 1 ]]; then
        SCREEN_GROUP[${#SCREEN_GROUP[@]}]=$g
        break
      fi
    done
  done
  if ((${#SCREEN_GROUP[@]})); then
    trap restore_terminal EXIT
    if ! run_menu; then
      clear_screen
      printf '%s\n' 'Tool selection cancelled; nothing was written.'
      exit 130
    fi
  fi
elif [[ "$MODE" == reconfigure ]]; then
  die "--reconfigure needs an interactive terminal"
fi

apply_dependencies
state="$(render_state)"
# Without any decision yet, leave no state file so the first interactive run
# still walks every group.
if [[ -n "$state" || -f "$STATE_FILE" ]]; then
  printf '%s\n' "$state" | write_atomic "$STATE_FILE"
fi
render_machine_config | write_atomic "$MACHINE_CONFIG"
report_written
report_dropped
report_undecided
