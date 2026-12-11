#!/usr/bin/env bash
# llm-workspace installer.
#
# Links this repo's GLOBAL_AGENTS.md into each selected AI coding tool's
# global instructions file, and installs the skill repos defined in
# skills.txt: cloned into a managed store, then connected to each tool
# either natively (plugin packs with per-tool markers) or by symlink.
# Also installs the spec-kit CLI (specify) with uv.
#
# Only tools already installed on this machine can be selected; their
# binaries are never installed.
#
# Usage:
#   ./install.sh [--claude] [--codex] [--opencode] [--agy] [--all]
#                [--update] [--dry-run]
#   curl -fsSL https://raw.githubusercontent.com/frasnym/llm-workspace/main/install.sh | bash -s -- [flags]
#
# Environment overrides (mainly for tests):
#   LLM_WORKSPACE_REPO_URL  clone URL used by the curl bootstrap
#   LLM_WORKSPACE_DIR       clone directory used by the curl bootstrap
#                           (default: ~/.llm-workspace)
set -uo pipefail

ALL_TOOLS="claude codex opencode agy"
MODE="install"
DRY_RUN=0
REQUESTED=""
FAILURES=0
FAILED_LIST=""
LINKED=0
SKIPPED_OK=0
BACKED_UP=0
NATIVE_OK=0

usage() {
  cat <<'EOF'
llm-workspace installer

Links GLOBAL_AGENTS.md into each selected tool's global instructions,
installs the skill repos from skills.txt (see that file for the format),
and installs the spec-kit CLI (specify) with uv.

Usage:
  ./install.sh [options]
  curl -fsSL https://raw.githubusercontent.com/frasnym/llm-workspace/main/install.sh | bash -s -- [options]

Options:
  --claude       Claude Code      (only if installed)
  --codex        Codex CLI        (only if installed)
  --opencode     OpenCode         (only if installed)
  --agy          Antigravity CLI  (only if installed)
  --all          All detected tools (default when no tool is selected
                 and stdin is not a terminal)
  --update       Pull this repo and every skill repo, re-connect, and
                 upgrade specify
  --dry-run      Print what would happen; change nothing
  -h, --help     Show this help

With no tool selected on a terminal, you get an interactive picker.
Uninstalled tools are skipped with a warning; their binaries are never installed.

Existing files in the way are moved to <path>.bak.<timestamp>, never deleted.
EOF
}

warn() { printf 'warning: %s\n' "$*" >&2; }
info() { printf '%s\n' "$*"; }

record_failure() {
  FAILURES=$((FAILURES + 1))
  FAILED_LIST="${FAILED_LIST}
  - $1"
}

timestamp() { date +%Y%m%d%H%M%S; }

# ---------- tool metadata ----------

detected() { command -v "$1" >/dev/null 2>&1; }

global_target() {
  case "$1" in
    claude)   printf '%s/CLAUDE.md' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" ;;
    codex)    printf '%s/AGENTS.md' "${CODEX_HOME:-$HOME/.codex}" ;;
    opencode) printf '%s/opencode/AGENTS.md' "${XDG_CONFIG_HOME:-$HOME/.config}" ;;
    agy)      printf '%s/.gemini/GEMINI.md' "$HOME" ;;
  esac
}

skills_dir() {
  case "$1" in
    claude)   printf '%s/skills' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" ;;
    codex)    printf '%s/.agents/skills' "$HOME" ;;
    opencode) printf '%s/opencode/skills' "${XDG_CONFIG_HOME:-$HOME/.config}" ;;
    agy)      printf '%s/.gemini/skills' "$HOME" ;;
  esac
}

has_marker() {
  # has_marker <tool> <store_dir>
  case "$1" in
    claude)   [ -f "$2/.claude-plugin/plugin.json" ] ;;
    codex)    [ -f "$2/.codex-plugin/plugin.json" ] || [ -f "$2/.agents/plugins/marketplace.json" ] ;;
    opencode) [ -d "$2/.opencode" ] ;;
    agy)      [ -f "$2/.antigravity-plugin/plugin.json" ] || [ -f "$2/.gemini-plugin/plugin.json" ] ;;
    *)        return 1 ;;
  esac
}

# ---------- linking ----------

backup_path() {
  local dst=$1 bak
  bak="${dst}.bak.$(timestamp)"
  [ -e "$bak" ] || [ -L "$bak" ] && bak="${bak}.$$"
  mv "$dst" "$bak"
  BACKED_UP=$((BACKED_UP + 1))
  info "  backup: $bak"
}

link_path() {
  # link_path <src> <dst>
  local src=$1 dst=$2 parent
  parent=$(dirname "$dst")
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    SKIPPED_OK=$((SKIPPED_OK + 1))
    info "  ok (already linked): $dst"
    return 0
  fi
  if [ "$DRY_RUN" = "1" ]; then
    if [ -e "$dst" ] || [ -L "$dst" ]; then
      info "  would backup $dst -> ${dst}.bak.<timestamp>"
    fi
    info "  would link: $dst -> $src"
    return 0
  fi
  mkdir -p "$parent" || { record_failure "mkdir $parent"; return 1; }
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    backup_path "$dst" || { record_failure "backup $dst"; return 1; }
  fi
  if ln -s "$src" "$dst"; then
    LINKED=$((LINKED + 1))
    info "  linked: $dst -> $src"
    return 0
  fi
  record_failure "link $dst -> $src"
  return 1
}

prune_stale_links() {
  # Remove symlinks in <skills_dir> that point into the managed store but
  # whose source no longer exists (skill removed upstream).
  local dir=$1 p target
  [ -d "$dir" ] || return 0
  for p in "$dir"/*; do
    [ -L "$p" ] || continue
    target=$(readlink "$p")
    case "$target" in
      "$SKILLS_STORE"/*)
        if [ ! -e "$target" ]; then
          if [ "$DRY_RUN" = "1" ]; then
            info "  would prune stale link: $p"
          else
            rm -f "$p" && info "  pruned stale link: $p"
          fi
        fi
        ;;
    esac
  done
  return 0
}

# ---------- small helpers ----------

json_name() {
  # Print the top-level "name" of a JSON file (empty when absent).
  local file=$1
  [ -f "$file" ] || return 0
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json,sys
try:
    print(json.load(open(sys.argv[1])).get("name", ""))
except Exception:
    pass' "$file" 2>/dev/null && return 0
  fi
  sed -n 's/.*"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$file" | head -n 1
}

CAP_OUT=""
run_cap() {
  CAP_OUT=$("$@" 2>&1)
}

show_cap() {
  printf '%s\n' "$CAP_OUT" | head -n 3 | sed 's/^/    | /' >&2
}

# ---------- native per-tool adapters ----------
# Each returns 0 when the tool's native install succeeded (or is already
# installed), 1 otherwise. In dry-run they print the command and return 0.

native_claude() {
  # native_claude <name> <url> <store_dir> <override>
  local name=$1 url=$2 store=$3 ov=$4 coord="" plugin_name="" mp_name=""
  if [ "$DRY_RUN" = "1" ]; then
    info "  would run: claude plugin install <coordinate> (for $name)"
    return 0
  fi
  case "$ov" in
    ""|auto|skills) ;;
    *) coord=$ov ;;
  esac
  if [ -z "$coord" ]; then
    plugin_name=$(json_name "$store/.claude-plugin/plugin.json")
    mp_name=$(json_name "$store/.claude-plugin/marketplace.json")
    [ -n "$plugin_name" ] && [ -n "$mp_name" ] && coord="${plugin_name}@${mp_name}"
  fi
  if [ -n "$coord" ]; then
    if [ "$MODE" = "update" ]; then
      if run_cap claude plugin update "$coord"; then NATIVE_OK=$((NATIVE_OK + 1)); return 0; fi
    else
      if claude plugin list 2>/dev/null | grep -Fq "$coord"; then
        info "  claude plugin already installed: $coord"
        NATIVE_OK=$((NATIVE_OK + 1))
        return 0
      fi
    fi
    if [ -n "$mp_name" ]; then
      # Register the cloned repo as a marketplace, then install from it.
      run_cap claude plugin marketplace add "$store" || true
      if run_cap claude plugin install "$coord"; then NATIVE_OK=$((NATIVE_OK + 1)); return 0; fi
      show_cap
      # Retry registering via the GitHub shorthand derived from the URL.
      case "$url" in
        https://github.com/*)
          local shorthand
          shorthand=$(printf '%s' "$url" | sed -e 's#https://github.com/##' -e 's#\.git$##')
          run_cap claude plugin marketplace add "$shorthand" || true
          if run_cap claude plugin install "$coord"; then NATIVE_OK=$((NATIVE_OK + 1)); return 0; fi
          show_cap
          ;;
      esac
    else
      if run_cap claude plugin install "$coord"; then NATIVE_OK=$((NATIVE_OK + 1)); return 0; fi
      show_cap
    fi
  fi
  # Last resort: install straight from the local clone.
  if run_cap claude plugin install "$store"; then NATIVE_OK=$((NATIVE_OK + 1)); return 0; fi
  show_cap
  return 1
}

native_codex() {
  # native_codex <name> <url> <store_dir> <override>
  local name=$1 url=$2 store=$3 ov=$4 coord="" plugin_name="" mp_name=""
  if [ "$DRY_RUN" = "1" ]; then
    info "  would run: codex plugin add <coordinate> (for $name)"
    return 0
  fi
  codex plugin --help >/dev/null 2>&1 || return 1
  case "$ov" in
    ""|auto|skills) ;;
    *) coord=$ov ;;
  esac
  if [ -z "$coord" ]; then
    plugin_name=$(json_name "$store/.codex-plugin/plugin.json")
    mp_name=$(json_name "$store/.agents/plugins/marketplace.json")
    [ -n "$plugin_name" ] && [ -n "$mp_name" ] && coord="${plugin_name}@${mp_name}"
    if [ -n "$coord" ]; then
      run_cap codex plugin marketplace add "$store" || true
    fi
  fi
  [ -n "$coord" ] || return 1
  if [ "$MODE" = "update" ]; then
    run_cap codex plugin marketplace upgrade >/dev/null 2>&1 || true
  elif codex plugin list 2>/dev/null | grep -Fq "$coord"; then
    info "  codex plugin already installed: $coord"
    NATIVE_OK=$((NATIVE_OK + 1))
    return 0
  fi
  if run_cap codex plugin add "$coord"; then NATIVE_OK=$((NATIVE_OK + 1)); return 0; fi
  show_cap
  return 1
}

opencode_spec() {
  # opencode_spec <name> <url> <ref>
  local name=$1 url=$2 ref=$3 spec
  case "$url" in
    https://github.com/*) case "$url" in *.git) ;; *) url="${url}.git" ;; esac ;;
  esac
  spec="${name}@git+${url}"
  [ -n "$ref" ] && spec="${spec}#${ref}"
  printf '%s' "$spec"
}

print_opencode_snippet() {
  local spec=$1 name=$2
  warn "manual OpenCode setup for ${name}: add to ~/.config/opencode/opencode.json:"
  printf '  { "plugin": ["%s"] }   (v1)  or  { "plugins": ["%s"] }   (v2.0.4+)\n' "$spec" "$spec" >&2
}

native_opencode() {
  # native_opencode <name> <url> <ref>
  local name=$1 url=$2 ref=$3
  local cfg_dir spec major
  cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
  spec=$(opencode_spec "$name" "$url" "$ref")
  if [ "$DRY_RUN" = "1" ]; then
    info "  would add opencode plugin spec: $spec"
    return 0
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    warn "python3 not found; cannot merge opencode.json safely"
    print_opencode_snippet "$spec" "$name"
    return 1
  fi
  major=$(opencode --version 2>/dev/null | head -n 1 | sed -n 's/[^0-9]*\([0-9][0-9]*\).*/\1/p')
  [ -n "$major" ] || major=1
  mkdir -p "$cfg_dir" || return 1
  if run_cap python3 - "$cfg_dir/opencode.json" "$spec" "$major" "$MODE" <<'PYEOF'
import json, os, sys

path, spec, major, mode = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
cfg = {}
if os.path.exists(path):
    with open(path) as fh:
        cfg = json.load(fh)
if "plugins" in cfg:
    key = "plugins"
elif "plugin" in cfg:
    key = "plugin"
else:
    key = "plugins" if major >= 2 else "plugin"
for k in ("plugin", "plugins"):
    if isinstance(cfg.get(k), list):
        cfg[k] = [x for x in cfg[k] if x != spec]
cfg.setdefault(key, []).append(spec)
for k in ("plugin", "plugins"):
    if k != key and cfg.get(k) == []:
        del cfg[k]
with open(path, "w") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
PYEOF
  then
    NATIVE_OK=$((NATIVE_OK + 1))
    info "  opencode plugin configured: $spec"
    return 0
  fi
  show_cap
  print_opencode_snippet "$spec" "$name"
  return 1
}

native_agy() {
  # native_agy <name> <url> <override>
  local name=$1 url=$2 ov=$3
  local target=$url
  case "$ov" in
    ""|auto|skills|plugin) ;;
    *) target=$ov ;;
  esac
  if [ "$DRY_RUN" = "1" ]; then
    info "  would run: agy plugin install $target"
    return 0
  fi
  if run_cap agy plugin install "$target"; then
    NATIVE_OK=$((NATIVE_OK + 1))
    info "  agy plugin installed: $target"
    return 0
  fi
  show_cap
  return 1
}

try_native() {
  # try_native <tool> <name> <url> <ref> <store_dir> <override>
  case "$1" in
    claude)   native_claude "$2" "$3" "$5" "$6" ;;
    codex)    native_codex "$2" "$3" "$5" "$6" ;;
    opencode) native_opencode "$2" "$3" "$4" ;;
    agy)      native_agy "$2" "$3" "$6" ;;
    *)        return 1 ;;
  esac
}

# ---------- skill store ----------

clone_repo() {
  # clone_repo <url> <ref> <dest>
  local url=$1 ref=$2 dest=$3
  if [ -n "$ref" ]; then
    run_cap git clone -q --branch "$ref" "$url" "$dest"
  else
    run_cap git clone -q "$url" "$dest"
  fi
}

pull_store() {
  # pull_store <store_dir> <ref>
  local store=$1 ref=$2
  if [ -n "$ref" ] && git -C "$store" rev-parse --verify -q "refs/tags/$ref" >/dev/null 2>&1; then
    run_cap git -C "$store" checkout -q "$ref" && return 0
    show_cap
    return 1
  fi
  if [ -n "$ref" ]; then
    run_cap git -C "$store" checkout -q "$ref" || { show_cap; return 1; }
    run_cap git -C "$store" pull -q --ff-only origin "$ref" && return 0 || { show_cap; return 1; }
  fi
  run_cap git -C "$store" pull -q --ff-only && return 0 || { show_cap; return 1; }
}

# ensure_store_clone <name> <url> <ref>
# Returns 0 = ready, 1 = failed (recorded), 2 = dry-run planned (no clone).
ensure_store_clone() {
  local name=$1 url=$2 ref=$3 remote=""
  STORE_DIR="$SKILLS_STORE/$name"
  if [ -d "$STORE_DIR/.git" ]; then
    remote=$(git -C "$STORE_DIR" remote get-url origin 2>/dev/null || true)
    if [ "$remote" = "$url" ]; then
      return 0
    fi
    case "$STORE_DIR" in
      "$SKILLS_STORE"/*) ;;
      *) record_failure "skill $name: refusing to replace unexpected path $STORE_DIR"; return 1 ;;
    esac
    if [ "$DRY_RUN" = "1" ]; then
      info "  would re-clone $name (remote changed: $remote -> $url)"
      return 2
    fi
    info "  remote changed for $name ($remote -> $url); re-cloning managed store entry"
    rm -rf "$STORE_DIR"
  fi
  if [ "$DRY_RUN" = "1" ]; then
    info "  would clone $url -> $STORE_DIR"
    return 2
  fi
  mkdir -p "$SKILLS_STORE" || { record_failure "skill $name: cannot create $SKILLS_STORE"; return 1; }
  if clone_repo "$url" "$ref" "$STORE_DIR"; then
    info "  cloned skill repo: $name"
    return 0
  fi
  show_cap
  record_failure "skill $name: clone failed ($url)"
  return 1
}

DISCOVERED=""
discover_skills() {
  # discover_skills <store_dir> <entry_name>
  # Fills DISCOVERED with lines "<link_name>\t<src_path>".
  # With E_PATH set, discovery starts at <store_dir>/<E_PATH> instead of
  # the repo root, and a single skill there takes the entry name as its
  # link name (folder basename may differ, e.g. skills/taste-skill).
  local store=$1 entry=$2 d base=$1
  DISCOVERED=""
  [ -n "$E_PATH" ] && base="$store/$E_PATH"
  if [ -f "$base/SKILL.md" ]; then
    DISCOVERED="${entry}	${base}"
    return 0
  fi
  if [ -d "$base/skills" ]; then
    for d in "$base"/skills/*/; do
      [ -d "$d" ] || continue
      [ -f "${d}SKILL.md" ] || continue
      local link_name=${d%/}
      link_name=$(basename "$link_name")
      if [ -n "$DISCOVERED" ]; then
        DISCOVERED="${DISCOVERED}
${link_name}	${d%/}"
      else
        DISCOVERED="${link_name}	${d%/}"
      fi
    done
  fi
  return 0
}

override_for() {
  case "$1" in
    claude)   printf '%s' "$OV_CLAUDE" ;;
    codex)    printf '%s' "$OV_CODEX" ;;
    opencode) printf '%s' "$OV_OPENCODE" ;;
    agy)      printf '%s' "$OV_AGY" ;;
  esac
}

process_entry() {
  # Globals set by the manifest parser: E_NAME E_URL E_REF OV_*
  local rc=0 native_done=0
  info "skill: $E_NAME ($E_URL)"
  ensure_store_clone "$E_NAME" "$E_URL" "$E_REF"
  rc=$?
  if [ "$rc" = "1" ]; then
    return 0
  fi
  if [ "$rc" = "2" ]; then
    # Dry-run without an existing clone: discovery happens after cloning.
    local t
    for t in $SELECTED; do
      info "  would connect skill $E_NAME to $t (native plugin or skills symlink, decided after clone)"
    done
    return 0
  fi
  if [ "$MODE" = "update" ]; then
    if pull_store "$STORE_DIR" "$E_REF"; then
      info "  updated skill repo: $E_NAME"
    else
      warn "pull failed for skill $E_NAME (continuing with existing clone)"
      record_failure "skill $E_NAME: git pull failed"
    fi
  fi
  discover_skills "$STORE_DIR" "$E_NAME"
  local tool ov use_native
  for tool in $SELECTED; do
    ov=$(override_for "$tool")
    use_native=0
    if [ "$ov" = "skills" ]; then
      use_native=0
    elif [ "$ov" != "auto" ]; then
      use_native=1
    elif [ -z "$E_PATH" ] && has_marker "$tool" "$STORE_DIR"; then
      # path= entries are plain subdir skills: markers at the repo root
      # describe the whole repo plugin, not the extracted subdir skill.
      use_native=1
    fi
    if [ "$use_native" = "1" ]; then
      if try_native "$tool" "$E_NAME" "$E_URL" "$E_REF" "$STORE_DIR" "$ov"; then
        native_done=$((native_done + 1))
        continue
      fi
      warn "native install failed for $tool ($E_NAME) -- falling back to skills symlink"
      record_failure "skill $E_NAME: native install failed for $tool (skills symlink fallback used)"
    fi
    # Skills symlink path (default, forced, or native fallback).
    if [ -z "$DISCOVERED" ]; then
      continue
    fi
    local link_name src_path sdir
    sdir=$(skills_dir "$tool")
    while IFS='	' read -r link_name src_path; do
      [ -n "$link_name" ] || continue
      link_path "$src_path" "$sdir/$link_name"
    done <<< "$DISCOVERED"
  done
  if [ -z "$DISCOVERED" ] && [ "$native_done" = "0" ] && [ "$DRY_RUN" != "1" ]; then
    warn "no SKILL.md found in skill repo $E_NAME (root or skills/*/)"
    record_failure "skill $E_NAME: no SKILL.md discovered"
  fi
  return 0
}

process_manifest() {
  local line ename eurl erest tok k
  E_REF=""; E_PATH=""; OV_CLAUDE="auto"; OV_CODEX="auto"; OV_OPENCODE="auto"; OV_AGY="auto"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      ''|'#'*) continue ;;
    esac
    ename=""; eurl=""; erest=""
    read -r ename eurl erest <<EOF
$line
EOF
    E_NAME=$ename; E_URL=$eurl; E_REF=""; E_PATH=""
    OV_CLAUDE="auto"; OV_CODEX="auto"; OV_OPENCODE="auto"; OV_AGY="auto"
    case "$ename" in
      ""|*[!A-Za-z0-9._-]*)
        warn "skipping malformed skills.txt line: $line"
        record_failure "skills.txt: malformed line: $line"
        continue
        ;;
    esac
    if [ -z "$eurl" ]; then
      warn "skipping skills.txt entry without URL: $line"
      record_failure "skills.txt: missing URL for $ename"
      continue
    fi
    for tok in $erest; do
      case "$tok" in
        *=*)
          k=${tok%%=*}
          case "$k" in
            claude)   OV_CLAUDE=${tok#*=} ;;
            codex)    OV_CODEX=${tok#*=} ;;
            opencode) OV_OPENCODE=${tok#*=} ;;
            agy)      OV_AGY=${tok#*=} ;;
            path)     E_PATH=${tok#*=} ;;
            *) warn "unknown override '$k' in skills.txt line for $ename (ignored)" ;;
          esac
          ;;
        *)
          if [ -z "$E_REF" ]; then E_REF=$tok; fi
          ;;
      esac
    done
    case "$E_PATH" in
      /*|..|../*|*/..|*/../*)
        warn "skipping skills.txt entry with unsafe path= value: $line"
        record_failure "skills.txt: unsafe path= for $ename"
        continue
        ;;
    esac
    process_entry
  done < "$CLONE_DIR/skills.txt"
}

# ---------- spec-kit ----------

install_specify() {
  if [ "$DRY_RUN" = "1" ]; then
    info "  would run: uv tool install specify-cli"
    [ "$MODE" = "update" ] && info "  would run: uv tool upgrade specify-cli"
    return 0
  fi
  if ! command -v uv >/dev/null 2>&1; then
    warn "uv not found; install it (https://docs.astral.sh/uv/) to get specify"
    record_failure "specify: uv not found"
    return 1
  fi
  if run_cap uv tool install specify-cli &&
    { [ "$MODE" != "update" ] || run_cap uv tool upgrade specify-cli; }; then
    info "  specify ready (run in a repo: specify init --here --integration <tool>)"
    return 0
  fi
  show_cap
  record_failure "specify: uv failed"
  return 1
}

# ---------- tool selection ----------

select_tools() {
  SELECTED=""
  local t requested req_list=""
  for t in $ALL_TOOLS; do
    case " $REQUESTED " in *" $t "*) req_list="$req_list $t" ;; esac
  done
  if [ -z "$req_list" ]; then
    if [ -t 0 ]; then
      pick_tools_interactive
      req_list=$PICKED
    else
      req_list=$ALL_TOOLS
    fi
  fi
  for t in $req_list; do
    if detected "$t"; then
      SELECTED="$SELECTED $t"
    else
      warn "$t not found on PATH -- skipping (only installed tools can be selected)"
    fi
  done
  case "$SELECTED" in
    " "*) SELECTED=${SELECTED# } ;;
  esac
}

PICKED=""
pick_tools_interactive() {
  local i=1 t reply tries=0 n pick tool_names=""
  info "Detected tools:"
  for t in $ALL_TOOLS; do
    if detected "$t"; then
      printf '  [%s] %s\n' "$i" "$t"
    else
      printf '  [%s] %s (not installed -- unavailable)\n' "$i" "$t"
    fi
    tool_names="$tool_names $t"
    i=$((i + 1))
  done
  PICKED=""
  while [ "$tries" -lt 3 ]; do
    tries=$((tries + 1))
    printf 'Select tools by number, comma or space separated (Enter = all detected): '
    reply=""
    read -r reply || reply=""
    if [ -z "$reply" ]; then
      PICKED=$ALL_TOOLS
      return 0
    fi
    PICKED=""
    local bad=0 tok idx=0
    for tok in $(printf '%s' "$reply" | tr ',' ' '); do
      case "$tok" in
        claude|codex|opencode|agy) PICKED="$PICKED $tok" ;;
        [0-9])
          idx=0
          for t in $ALL_TOOLS; do
            idx=$((idx + 1))
            if [ "$idx" = "$tok" ]; then PICKED="$PICKED $t"; fi
          done
          ;;
        *) bad=1 ;;
      esac
    done
    if [ "$bad" = "0" ] && [ -n "$PICKED" ]; then
      return 0
    fi
    warn "could not understand '$reply', try again"
  done
  warn "interactive selection failed; using all detected tools"
  PICKED=$ALL_TOOLS
  return 0
}

# ---------- bootstrap (curl | bash) ----------

find_clone_dir() {
  local src="${BASH_SOURCE[0]:-}" dir=""
  if [ -n "$src" ] && [ -f "$src" ]; then
    dir=$(cd "$(dirname "$src")" 2>/dev/null && pwd || true)
    if [ -n "$dir" ] && [ -f "$dir/GLOBAL_AGENTS.md" ] && [ -f "$dir/skills.txt" ]; then
      printf '%s' "$dir"
      return 0
    fi
  fi
  return 1
}

bootstrap_if_needed() {
  local dest="${LLM_WORKSPACE_DIR:-$HOME/.llm-workspace}"
  local url="${LLM_WORKSPACE_REPO_URL:-https://github.com/frasnym/llm-workspace.git}"
  if CLONE_DIR=$(find_clone_dir); then
    return 0
  fi
  if ! command -v git >/dev/null 2>&1; then
    warn "git is required to clone llm-workspace but was not found on PATH"
    warn "install git, or clone https://github.com/frasnym/llm-workspace yourself and run ./install.sh inside it"
    exit 1
  fi
  if [ -d "$dest/.git" ] && [ -f "$dest/install.sh" ]; then
    exec "$dest/install.sh" "$@"
  fi
  if [ -e "$dest" ]; then
    warn "$dest exists but is not an llm-workspace clone; refusing to touch it"
    warn "move it aside, or set LLM_WORKSPACE_DIR to another path"
    exit 1
  fi
  if [ "$DRY_RUN" = "1" ]; then
    info "would clone $url -> $dest"
    info "would then run: $dest/install.sh $*"
    CLONE_DIR=$dest
    return 0
  fi
  info "cloning llm-workspace to $dest ..."
  if ! git clone -q "$url" "$dest"; then
    warn "clone failed: $url"
    exit 1
  fi
  exec "$dest/install.sh" "$@"
}

# ---------- main ----------

main() {
  local arg
  # Pre-scan for --help/--dry-run so curl bootstrap behaves sensibly.
  for arg in "$@"; do
    case "$arg" in
      -h|--help) usage; exit 0 ;;
      --dry-run) DRY_RUN=1 ;;
    esac
  done

  REQUESTED=""
  for arg in "$@"; do
    case "$arg" in
      --)
        ;;
      --claude)   REQUESTED="$REQUESTED claude" ;;
      --codex)    REQUESTED="$REQUESTED codex" ;;
      --opencode) REQUESTED="$REQUESTED opencode" ;;
      --agy)      REQUESTED="$REQUESTED agy" ;;
      --all)      REQUESTED=" $ALL_TOOLS" ;;
      --update)   MODE="update" ;;
      --dry-run)  ;;
      -*)
        warn "unknown option: $arg"
        usage >&2
        exit 2
        ;;
      *)
        warn "unexpected argument: $arg"
        usage >&2
        exit 2
        ;;
    esac
  done

  SKILLS_STORE="${XDG_DATA_HOME:-$HOME/.local/share}/llm-workspace/skills"
  CLONE_DIR=""
  bootstrap_if_needed "$@"

  if [ "$MODE" = "update" ]; then
    if [ -d "$CLONE_DIR/.git" ]; then
      info "updating llm-workspace clone ..."
      if ! run_cap git -C "$CLONE_DIR" pull -q --ff-only; then
        show_cap
        warn "could not fast-forward $CLONE_DIR (continuing)"
        record_failure "llm-workspace clone: git pull --ff-only failed"
      fi
    else
      warn "$CLONE_DIR is not a git checkout; skipping pull"
    fi
  fi

  select_tools
  if [ -z "$SELECTED" ]; then
    warn "no supported tools found on PATH (looked for: $ALL_TOOLS)"
    warn "install at least one of claude / codex / opencode / agy, then re-run"
    exit 1
  fi
  info "selected tools: $SELECTED"

  local tool
  for tool in $SELECTED; do
    link_path "$CLONE_DIR/GLOBAL_AGENTS.md" "$(global_target "$tool")"
  done

  if [ -f "$CLONE_DIR/skills.txt" ]; then
    process_manifest
    for tool in $SELECTED; do
      prune_stale_links "$(skills_dir "$tool")"
    done
  else
    warn "skills.txt not found in $CLONE_DIR -- skipping skills"
    record_failure "skills.txt missing in clone"
  fi

  install_specify

  info "---"
  if [ "$DRY_RUN" = "1" ]; then
    info "dry-run: nothing was changed"
  else
    info "linked: $LINKED, already ok: $SKIPPED_OK, backups: $BACKED_UP, native plugin installs: $NATIVE_OK"
  fi
  if [ "$FAILURES" != "0" ]; then
    warn "$FAILURES failure(s):$FAILED_LIST"
    exit 1
  fi
  info "done. Restart your tools (or start a new session) to pick up changes."
  return 0
}

main "$@"
