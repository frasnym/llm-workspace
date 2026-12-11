#!/usr/bin/env bash
# Sandbox tests for install.sh. Run: bash tests/install.test.sh
# Everything runs under a temp HOME with stub claude/codex/opencode/agy/uv
# binaries (the real CLIs would mutate real user config). Skill repos are
# local git fixtures cloned via file:// URLs. Assertions check real
# filesystem effects: symlinks, backups, written config, exit codes.
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/llm-workspace-tests.XXXXXX")
WORK=$(cd "$WORK" && pwd)
trap 'if [ "${KEEP:-0}" != "1" ]; then rm -rf "$WORK"; else echo "Kept sandbox: $WORK"; fi' EXIT

PASS_COUNT=0
FAIL_COUNT=0
CASE_FAIL=0

# ---------- assertion helpers (each prints FAIL detail, bumps CASE_FAIL) ----------
fail_msg() { CASE_FAIL=$((CASE_FAIL + 1)); echo "    FAIL: $*"; }

a_exists() { [ -e "$2" ] || fail_msg "$1 -- expected exists: $2"; }
a_not_exists() { [ ! -e "$2" ] && [ ! -L "$2" ] || fail_msg "$1 -- expected absent: $2"; }
a_symlink_to() {
  local got
  got=$(readlink "$2" 2>/dev/null || true)
  [ "$got" = "$3" ] || fail_msg "$1 -- expected $2 -> $3, got '${got:-not-a-symlink}'"
}
a_contains() { grep -Fq "$3" "$2" 2>/dev/null || fail_msg "$1 -- expected '$3' in $2"; }
a_not_contains() { ! grep -Fq "$3" "$2" 2>/dev/null || fail_msg "$1 -- expected '$3' NOT in $2"; }
a_exit() { [ "$2" = "$3" ] || fail_msg "$1 -- expected exit $3, got $2"; }
a_exit_nonzero() { [ "$2" != "0" ] || fail_msg "$1 -- expected non-zero exit, got 0"; }

# ---------- fixture builders ----------
git_fixture() { git -c user.name=test -c user.email=test@example.com "$@"; }

make_pack_repo() {
  local dir=$1
  mkdir -p "$dir/skills/alpha" "$dir/skills/beta" "$dir/.claude-plugin" \
    "$dir/.opencode/plugins" "$dir/.codex-plugin" "$dir/.agents/plugins" \
    "$dir/.antigravity-plugin"
  printf '# Alpha skill\n' > "$dir/skills/alpha/SKILL.md"
  printf '# Beta skill\n' > "$dir/skills/beta/SKILL.md"
  printf '{"name":"packplug"}\n' > "$dir/.claude-plugin/plugin.json"
  printf '{"name":"packmp"}\n' > "$dir/.claude-plugin/marketplace.json"
  printf '{"name":"packplug"}\n' > "$dir/.codex-plugin/plugin.json"
  printf '{"name":"packmp","plugins":[]}\n' > "$dir/.agents/plugins/marketplace.json"
  printf '{"name":"packplug"}\n' > "$dir/.antigravity-plugin/plugin.json"
  printf '// pack plugin entry\n' > "$dir/.opencode/plugins/pack.js"
  git_fixture -C "$dir" init -q
  git_fixture -C "$dir" add -A
  git_fixture -C "$dir" commit -qm fixture
}

make_plain_repo() {
  local dir=$1
  mkdir -p "$dir"
  printf '# Plain skill\n' > "$dir/SKILL.md"
  git_fixture -C "$dir" init -q
  git_fixture -C "$dir" add -A
  git_fixture -C "$dir" commit -qm fixture
}

make_subrepo() {
  # Repo whose skill lives in a subdir, with a plugin marker at the root.
  local dir=$1
  mkdir -p "$dir/.claude/skills/sub-one" "$dir/.claude-plugin"
  printf '# Sub one skill\n' > "$dir/.claude/skills/sub-one/SKILL.md"
  printf '{"name":"subplug"}\n' > "$dir/.claude-plugin/plugin.json"
  git_fixture -C "$dir" init -q
  git_fixture -C "$dir" add -A
  git_fixture -C "$dir" commit -qm fixture
}

make_stub() {
  local bin_dir=$1 tool=$2
  cat > "$bin_dir/$tool" <<'STUB'
#!/usr/bin/env bash
tool=$(basename "$0")
printf '%s %s\n' "$tool" "$*" >> "${STUB_LOG:-/dev/null}"
if [ -f "${HOME}/.stub-fail-$tool" ]; then
  echo "$tool stub forced failure" >&2
  exit 1
fi
if [ "${1:-}" = "--version" ]; then
  if [ -f "${HOME}/.stub-version-$tool" ]; then
    cat "${HOME}/.stub-version-$tool"
  else
    echo "1.0.0"
  fi
  exit 0
fi
exit 0
STUB
  chmod +x "$bin_dir/$tool"
}

# fresh_sandbox <name>: sets T_HOME, T_BIN, T_CLONE, T_LOG, T_OUT
fresh_sandbox() {
  local name=$1
  T_HOME="$WORK/$name/home"
  T_BIN="$WORK/$name/bin"
  T_CLONE="$WORK/$name/clone"
  T_LOG="$WORK/$name/stub.log"
  T_OUT="$WORK/$name/out.txt"
  mkdir -p "$T_HOME" "$T_BIN" "$T_CLONE"
  cp "$REPO_ROOT/install.sh" "$T_CLONE/install.sh"
  cp "$REPO_ROOT/GLOBAL_AGENTS.md" "$T_CLONE/GLOBAL_AGENTS.md"
  printf '# placeholder manifest\n' > "$T_CLONE/skills.txt"
  : > "$T_LOG"
  make_stub "$T_BIN" claude
  make_stub "$T_BIN" codex
  make_stub "$T_BIN" opencode
  make_stub "$T_BIN" agy
  make_stub "$T_BIN" uv
}

run_installer() {
  env -u CODEX_HOME -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME -u XDG_DATA_HOME \
    -u LLM_WORKSPACE_REPO_URL -u LLM_WORKSPACE_DIR \
    HOME="$T_HOME" PATH="$T_BIN:$SAFE_PATH" STUB_LOG="$T_LOG" GIT_TERMINAL_PROMPT=0 \
    bash "$T_CLONE/install.sh" "$@" </dev/null > "$T_OUT" 2>&1
  LAST_EXIT=$?
}

manifest_main() {
  printf 'pack\tfile://%s\nplain\tfile://%s\n' "$PACKREPO" "$PLAINREPO" > "$T_CLONE/skills.txt"
}
manifest_plain_only() {
  printf 'plain\tfile://%s\n' "$PLAINREPO" > "$T_CLONE/skills.txt"
}
store_path() { printf '%s/.local/share/llm-workspace/skills/%s' "$T_HOME" "$1"; }

SAFE_PATH=$(dirname "$(command -v git)"):/usr/bin:/bin

PACKREPO="$WORK/src/packrepo"
PLAINREPO="$WORK/src/plainrepo"
SUBREPO="$WORK/src/subrepo"
mkdir -p "$WORK/src"
make_pack_repo "$PACKREPO"
make_plain_repo "$PLAINREPO"
make_subrepo "$SUBREPO"

# ---------- cases ----------
case_dry_run() {
  fresh_sandbox dryrun
  manifest_main
  run_installer --dry-run
  a_exit "dry-run exits 0" "$LAST_EXIT" 0
  a_not_exists "no claude config created" "$T_HOME/.claude"
  a_not_exists "skill store not created" "$T_HOME/.local"
  a_contains "output mentions pack entry" "$T_OUT" "pack"
}

case_claude_native() {
  fresh_sandbox claude
  manifest_main
  run_installer --claude
  a_exit "claude install exits 0" "$LAST_EXIT" 0
  a_symlink_to "CLAUDE.md links to repo file" "$T_HOME/.claude/CLAUDE.md" "$T_CLONE/GLOBAL_AGENTS.md"
  a_contains "marketplace registered from clone" "$T_LOG" "claude plugin marketplace add"
  a_contains "plugin installed by derived coordinate" "$T_LOG" "claude plugin install packplug@packmp"
  a_not_exists "no pack skill symlinks when native succeeds" "$T_HOME/.claude/skills/alpha"
  a_symlink_to "plain skill symlinked from store" "$T_HOME/.claude/skills/plain" "$(store_path plain)"
}

case_opencode_v1() {
  fresh_sandbox oc1
  manifest_main
  mkdir -p "$T_HOME/.config/opencode"
  printf '{"theme":"mine"}\n' > "$T_HOME/.config/opencode/opencode.json"
  run_installer --opencode
  a_exit "opencode v1 install exits 0" "$LAST_EXIT" 0
  a_symlink_to "opencode AGENTS.md linked" "$T_HOME/.config/opencode/AGENTS.md" "$T_CLONE/GLOBAL_AGENTS.md"
  python3 - "$T_HOME/.config/opencode/opencode.json" "$PACKREPO" <<'PYEOF' || fail_msg "opencode.json v1: plugin key + preserved theme"
import json, sys
cfg = json.load(open(sys.argv[1]))
spec = "pack@git+file://" + sys.argv[2]
assert cfg.get("theme") == "mine", cfg
assert spec in cfg.get("plugin", []), cfg
assert "plugins" not in cfg, cfg
PYEOF
  a_not_exists "no pack symlinks when plugin adapter succeeds" "$T_HOME/.config/opencode/skills/alpha"
  a_symlink_to "plain skill symlinked for opencode" "$T_HOME/.config/opencode/skills/plain" "$(store_path plain)"
}

case_opencode_v2() {
  fresh_sandbox oc2
  manifest_main
  printf 'opencode v2.1.0\n' > "$T_HOME/.stub-version-opencode"
  mkdir -p "$T_HOME/.config/opencode"
  printf '{}\n' > "$T_HOME/.config/opencode/opencode.json"
  run_installer --opencode
  a_exit "opencode v2 install exits 0" "$LAST_EXIT" 0
  python3 - "$T_HOME/.config/opencode/opencode.json" "$PACKREPO" <<'PYEOF' || fail_msg "opencode.json v2: plugins key"
import json, sys
cfg = json.load(open(sys.argv[1]))
spec = "pack@git+file://" + sys.argv[2]
assert spec in cfg.get("plugins", []), cfg
assert "plugin" not in cfg, cfg
PYEOF
}

case_codex_agy_native() {
  fresh_sandbox codexagy
  manifest_main
  run_installer --codex --agy
  a_exit "codex+agy install exits 0" "$LAST_EXIT" 0
  a_symlink_to "codex AGENTS.md linked" "$T_HOME/.codex/AGENTS.md" "$T_CLONE/GLOBAL_AGENTS.md"
  a_symlink_to "agy GEMINI.md linked" "$T_HOME/.gemini/GEMINI.md" "$T_CLONE/GLOBAL_AGENTS.md"
  a_contains "codex marketplace added" "$T_LOG" "codex plugin marketplace add"
  a_contains "codex plugin added by coordinate" "$T_LOG" "codex plugin add packplug@packmp"
  a_contains "agy plugin installed from url" "$T_LOG" "agy plugin install file://$PACKREPO"
  a_not_exists "no pack symlinks for codex when native succeeds" "$T_HOME/.agents/skills/alpha"
  a_symlink_to "plain skill symlinked for codex" "$T_HOME/.agents/skills/plain" "$(store_path plain)"
}

case_undetected_skipped() {
  fresh_sandbox undetected
  manifest_plain_only
  rm -f "$T_BIN/codex" "$T_BIN/opencode" "$T_BIN/agy"
  env -u CODEX_HOME -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME -u XDG_DATA_HOME \
    -u LLM_WORKSPACE_REPO_URL -u LLM_WORKSPACE_DIR \
    HOME="$T_HOME" PATH="$T_BIN:/usr/bin:/bin" STUB_LOG="$T_LOG" GIT_TERMINAL_PROMPT=0 \
    bash "$T_CLONE/install.sh" --codex --claude </dev/null > "$T_OUT" 2>&1
  LAST_EXIT=$?
  a_exit "undetected codex skipped, claude ok" "$LAST_EXIT" 0
  a_contains "skip warning names codex" "$T_OUT" "codex"
  a_contains "skip warning says not found" "$T_OUT" "not found"
  a_symlink_to "claude still linked" "$T_HOME/.claude/CLAUDE.md" "$T_CLONE/GLOBAL_AGENTS.md"
  a_not_exists "no codex config created" "$T_HOME/.codex"
}

case_backup_existing() {
  fresh_sandbox backup
  manifest_plain_only
  mkdir -p "$T_HOME/.claude"
  printf 'mine\n' > "$T_HOME/.claude/CLAUDE.md"
  run_installer --claude
  a_exit "backup install exits 0" "$LAST_EXIT" 0
  a_symlink_to "CLAUDE.md now linked" "$T_HOME/.claude/CLAUDE.md" "$T_CLONE/GLOBAL_AGENTS.md"
  local bak
  bak=$(ls "$T_HOME/.claude/CLAUDE.md.bak."* 2>/dev/null | head -n 1)
  if [ -z "$bak" ]; then
    fail_msg "backup of pre-existing CLAUDE.md missing"
  elif ! grep -Fq "mine" "$bak"; then
    fail_msg "backup content wrong: $bak"
  fi
}

case_idempotent() {
  fresh_sandbox idem
  manifest_main
  run_installer --claude
  a_exit "first run exits 0" "$LAST_EXIT" 0
  run_installer --claude
  a_exit "second run exits 0" "$LAST_EXIT" 0
  local n
  n=$(ls "$T_HOME/.claude/"*.bak.* 2>/dev/null | wc -l | tr -d ' ')
  [ "$n" = "0" ] || fail_msg "second run created backups (count=$n)"
  a_symlink_to "link still correct after rerun" "$T_HOME/.claude/CLAUDE.md" "$T_CLONE/GLOBAL_AGENTS.md"
}

case_native_failure_fallback() {
  fresh_sandbox fallback
  manifest_main
  : > "$T_HOME/.stub-fail-claude"
  run_installer --claude
  a_exit_nonzero "native failure reported via exit code" "$LAST_EXIT"
  a_contains "fallback warning printed" "$T_OUT" "falling back"
  a_symlink_to "alpha symlinked as fallback" "$T_HOME/.claude/skills/alpha" "$(store_path pack)/skills/alpha"
  a_symlink_to "beta symlinked as fallback" "$T_HOME/.claude/skills/beta" "$(store_path pack)/skills/beta"
}

case_bad_entry_isolated() {
  fresh_sandbox badentry
  printf 'bad\tfile://%s\npack\tfile://%s\nplain\tfile://%s\n' \
    "$WORK/does-not-exist" "$PACKREPO" "$PLAINREPO" > "$T_CLONE/skills.txt"
  run_installer --claude
  a_exit_nonzero "bad entry makes exit non-zero" "$LAST_EXIT"
  a_contains "failure names bad entry" "$T_OUT" "bad"
  a_symlink_to "plain still installed after bad entry" "$T_HOME/.claude/skills/plain" "$(store_path plain)"
}

case_update_prunes() {
  fresh_sandbox update
  printf 'pack\tfile://%s\tcodex=skills\n' "$PACKREPO" > "$T_CLONE/skills.txt"
  run_installer --codex
  a_exit "fallback install exits 0" "$LAST_EXIT" 0
  a_symlink_to "alpha linked" "$T_HOME/.agents/skills/alpha" "$(store_path pack)/skills/alpha"
  a_symlink_to "beta linked" "$T_HOME/.agents/skills/beta" "$(store_path pack)/skills/beta"
  # upstream: drop beta, add gamma
  rm -rf "$PACKREPO/skills/beta"
  mkdir -p "$PACKREPO/skills/gamma"
  printf '# Gamma skill\n' > "$PACKREPO/skills/gamma/SKILL.md"
  git_fixture -C "$PACKREPO" add -A
  git_fixture -C "$PACKREPO" commit -qm mutate
  run_installer --update --codex
  a_exit "update exits 0" "$LAST_EXIT" 0
  a_symlink_to "gamma linked after update" "$T_HOME/.agents/skills/gamma" "$(store_path pack)/skills/gamma"
  a_not_exists "beta pruned after update" "$T_HOME/.agents/skills/beta"
  a_symlink_to "alpha still linked after update" "$T_HOME/.agents/skills/alpha" "$(store_path pack)/skills/alpha"
}

case_bootstrap() {
  fresh_sandbox bootstrap
  local src="$WORK/bootstrap-src" bare="$WORK/bootstrap-bare.git" lonely="$WORK/lonely"
  mkdir -p "$src" "$lonely"
  cp "$REPO_ROOT/install.sh" "$src/install.sh"
  cp "$REPO_ROOT/GLOBAL_AGENTS.md" "$src/GLOBAL_AGENTS.md"
  printf 'plain\tfile://%s\n' "$PLAINREPO" > "$src/skills.txt"
  git_fixture -C "$src" init -q
  git_fixture -C "$src" add -A
  git_fixture -C "$src" commit -qm fixture
  git clone -q --bare "$src" "$bare"
  cp "$REPO_ROOT/install.sh" "$lonely/install.sh"
  env -u CODEX_HOME -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME -u XDG_DATA_HOME \
    -u LLM_WORKSPACE_DIR \
    HOME="$T_HOME" PATH="$T_BIN:$SAFE_PATH" STUB_LOG="$T_LOG" GIT_TERMINAL_PROMPT=0 \
    LLM_WORKSPACE_REPO_URL="file://$bare" \
    bash "$lonely/install.sh" --claude </dev/null > "$T_OUT" 2>&1
  LAST_EXIT=$?
  a_exit "bootstrap exits 0" "$LAST_EXIT" 0
  a_exists "default clone created" "$T_HOME/.llm-workspace/GLOBAL_AGENTS.md"
  a_symlink_to "link points into default clone" "$T_HOME/.claude/CLAUDE.md" "$T_HOME/.llm-workspace/GLOBAL_AGENTS.md"
}

case_path_subdir() {
  fresh_sandbox pathsub
  printf 'renamed-one\tfile://%s\tpath=.claude/skills/sub-one\n' "$SUBREPO" > "$T_CLONE/skills.txt"
  run_installer --claude
  a_exit "path entry exits 0" "$LAST_EXIT" 0
  a_symlink_to "link uses entry name, source is subdir" "$T_HOME/.claude/skills/renamed-one" "$(store_path renamed-one)/.claude/skills/sub-one"
  a_not_contains "no native plugin install for path entry" "$T_LOG" "claude plugin install"
}

case_shipped_manifest() {
  a_contains "shipped manifest lists superpowers" "$REPO_ROOT/skills.txt" "github.com/obra/superpowers"
  a_contains "shipped manifest lists ui-ux-pro-max" "$REPO_ROOT/skills.txt" "nextlevelbuilder/ui-ux-pro-max-skill"
  a_contains "shipped manifest lists design-taste-frontend" "$REPO_ROOT/skills.txt" "leonxlnx/taste-skill"
}

case_specify() {
  fresh_sandbox specify
  manifest_plain_only
  run_installer --claude --dry-run
  a_exit "dry-run exits 0" "$LAST_EXIT" 0
  a_not_contains "dry-run does not call uv" "$T_LOG" "uv tool"
  run_installer --claude
  a_exit "install exits 0" "$LAST_EXIT" 0
  a_contains "specify installed" "$T_LOG" "uv tool install specify-cli"
  run_installer --update --claude
  a_exit "update exits 0" "$LAST_EXIT" 0
  a_contains "specify upgraded" "$T_LOG" "uv tool upgrade specify-cli"
}

case_specify_without_uv() {
  fresh_sandbox nouv
  manifest_plain_only
  rm -f "$T_BIN/uv"
  SAFE_PATH=/usr/bin:/bin run_installer --claude
  a_exit_nonzero "missing uv reported via exit code" "$LAST_EXIT"
  a_contains "warning names uv" "$T_OUT" "uv not found"
  a_symlink_to "rest still installed" "$T_HOME/.claude/skills/plain" "$(store_path plain)"
}

# ---------- runner ----------
run_case() {
  CASE_FAIL=0
  "$1"
  if [ "$CASE_FAIL" = "0" ]; then
    PASS_COUNT=$((PASS_COUNT + 1))
    echo "PASS $1"
  else
    FAIL_COUNT=$((FAIL_COUNT + 1))
    echo "FAIL $1 ($CASE_FAIL assertion(s)) -- output: $T_OUT"
    if [ -f "${T_OUT:-}" ]; then sed 's/^/    | /' "$T_OUT" | tail -n 20; fi
  fi
}

run_case case_dry_run
run_case case_claude_native
run_case case_path_subdir
run_case case_opencode_v1
run_case case_opencode_v2
run_case case_codex_agy_native
run_case case_undetected_skipped
run_case case_backup_existing
run_case case_idempotent
run_case case_native_failure_fallback
run_case case_bad_entry_isolated
run_case case_update_prunes
run_case case_bootstrap
run_case case_shipped_manifest
run_case case_specify
run_case case_specify_without_uv

echo "---"
echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" = "0" ]
