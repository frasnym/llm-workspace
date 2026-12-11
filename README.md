# llm-workspace

Global agent configuration, installable on any machine with one command:

- `GLOBAL_AGENTS.md` symlinked into each selected tool's global instructions file.
- Skill repos defined in `skills.txt`, cloned into a managed store, then
  connected to each tool — through the tool's native plugin mechanism when
  the repo is a plugin pack, otherwise by symlinking its skills.
- The [spec-kit](https://github.com/github/spec-kit) CLI (`specify`),
  installed with `uv`.

Only AI tools already installed can be selected; their binaries are never
installed.

## Quick start

On a new machine (clones this repo to `~/.llm-workspace`, then installs):

```bash
curl -fsSL https://raw.githubusercontent.com/frasnym/llm-workspace/main/install.sh | bash -s -- --all
```

Or from an existing clone:

```bash
git clone https://github.com/frasnym/llm-workspace.git
cd llm-workspace
./install.sh --claude --opencode
```

Requirements: `bash`, `git` and [`uv`](https://docs.astral.sh/uv/) (for
`specify`; without it everything else installs and the run exits non-zero).
`python3` is used only to merge OpenCode's
plugin config safely; without it, that one step falls back gracefully
(see below).

## Options

| Flag | Meaning |
|---|---|
| `--claude` / `--codex` / `--opencode` / `--agy` | Select that tool (only works if installed) |
| `--all` | All detected tools |
| _(no tool flags, terminal)_ | Interactive picker |
| _(no tool flags, non-terminal)_ | All detected tools |
| `--update` | `git pull --ff-only` this repo and every skill repo, re-connect, and upgrade `specify` |
| `--dry-run` | Print every action; change nothing |
| `-h`, `--help` | Show help |

Plain re-running `./install.sh` re-links without pulling, so uncommitted
edits in a dev clone are live everywhere immediately.

## Where things go

| Tool | Global instructions (`GLOBAL_AGENTS.md` symlinked to) | Skills fallback dir |
|---|---|---|
| Claude Code | `~/.claude/CLAUDE.md` | `~/.claude/skills/` |
| Codex | `${CODEX_HOME:-~/.codex}/AGENTS.md` | `~/.agents/skills/` |
| OpenCode | `${XDG_CONFIG_HOME:-~/.config}/opencode/AGENTS.md` | `${XDG_CONFIG_HOME:-~/.config}/opencode/skills/` |
| Antigravity (`agy`) | `~/.gemini/GEMINI.md` | `~/.gemini/skills/` |

Skill clones live in `${XDG_DATA_HOME:-~/.local/share}/llm-workspace/skills/<name>`.

## Defining skills (`skills.txt`)

One repo per line, whitespace separated:

```
name <TAB> git-url [<TAB> ref] [<TAB> tool=value ...]
```

- `ref` — optional branch or tag (default: repo's default branch).
- `tool=value` overrides, where tool is `claude`, `codex`, `opencode`, or `agy`:
  - `skills` forces plain symlink install for that tool.
  - `claude=<name>@<marketplace>` / `codex=<name>@<marketplace>` give the exact plugin coordinate.
- `path=<subdir>` — the skill lives in this subdir of the cloned repo
  (e.g. `path=.claude/skills/ui-ux-pro-max`). The entry name becomes the
  link name. Path entries always use symlink install unless a tool
  coordinate above forces native.

Ships with:

```
superpowers	https://github.com/obra/superpowers	claude=superpowers@claude-plugins-official
ui-ux-pro-max	https://github.com/nextlevelbuilder/ui-ux-pro-max-skill	path=.claude/skills/ui-ux-pro-max
ui-styling	https://github.com/nextlevelbuilder/ui-ux-pro-max-skill	path=.claude/skills/ui-styling
design-taste-frontend	https://github.com/leonxlnx/taste-skill	path=skills/taste-skill
```

Add a skill by adding one line. Examples for other shapes:

```
# Single-skill repo (SKILL.md at repo root)
my-skill	https://github.com/you/my-skill

# Multi-skill pack (skills/*/SKILL.md), pinned to a tag
some-pack	https://github.com/you/some-pack	v1.2.0

# Pack, but Claude should use symlinks instead of the plugin
other-pack	https://github.com/you/other-pack	main	claude=skills
```

## spec-kit

`specify` is installed once per machine, but spec-kit's commands and templates
live in each project. In a repo where you want spec-driven development, run:

```bash
specify init --here --integration claude   # or codex, opencode, agy
```

If your shell cannot find `specify`, run `uv tool update-shell` and open a new
terminal.

## How per-tool install works

After cloning a repo to the store, the installer looks for per-tool markers
and uses that tool's native mechanism when present:

| Marker in repo | Tool | Native install |
|---|---|---|
| `.claude-plugin/plugin.json` | Claude Code | `claude plugin marketplace add <clone>`, then `claude plugin install <name>@<marketplace>` from the repo's own `plugin.json`/`marketplace.json` (or the `claude=` override) |
| `.codex-plugin/plugin.json` or `.agents/plugins/marketplace.json` | Codex | `codex plugin marketplace add <clone>`, then `codex plugin add <name>@<marketplace>` |
| `.opencode/` | OpenCode | Merge `<name>@git+<url>` into `~/.config/opencode/opencode.json` under `plugin` (v1) or `plugins` (v2.0.4+), key chosen from `opencode --version` and existing config |
| `.antigravity-plugin/plugin.json` or `.gemini-plugin/plugin.json` | Antigravity | `agy plugin install <git-url>` |

When the native install succeeds, skills are **not** also symlinked for that
tool (the plugin registers them itself). When it fails or is unavailable
(old CLI without the plugin subcommand, no `python3` for the OpenCode merge,
unparseable `opencode.json`), the installer falls back to symlinked skills
for that tool and warns loudly. Repos with no markers always use symlinks:
the repo root as one skill if it has `SKILL.md`, otherwise every
`skills/*/SKILL.md` subfolder as its own skill.

`--update` additionally refreshes native installs: Claude via
`claude plugin update`, Codex by re-adding from the refreshed marketplace,
OpenCode by removing and re-adding its spec, Antigravity by re-running
`agy plugin install` (its documented update method).

## Safety

- An already-correct symlink is a no-op.
- Anything else in the way (real file, directory, wrong symlink) is moved to
  `<path>.bak.<timestamp>` before linking — never deleted.
- Symlinks that point into the skill store but whose source was removed
  upstream are pruned on re-run.
- One bad skill repo never blocks the others; failures are listed at the end
  and the exit code is non-zero.
- `--dry-run` changes nothing, including not cloning.

## Updating

```bash
./install.sh --update            # all detected tools
./install.sh --update --claude   # one tool's links + plugins, and specify
./install.sh --update --dry-run  # preview
```

## Caveats

- Restart each tool (or start a new session) after installing/updating.
- OpenCode's plugin manager can pin a resolved git spec in its cache; if a
  superpowers update does not appear, clear OpenCode's plugin cache or
  re-run `./install.sh --update --opencode`.
- `opencode.json` is merged as strict JSON; a JSONC file with comments will
  fail the merge, fall back to symlinked skills, and print the manual snippet.
- Claude coordinates: the shipped `superpowers` entry uses the official
  marketplace coordinate (`superpowers@claude-plugins-official`). Without an
  override the installer derives the coordinate from the repo's own
  marketplace/plugin manifests.

## Environment overrides

| Variable | Use |
|---|---|
| `LLM_WORKSPACE_REPO_URL` | Clone URL for the curl bootstrap (default: this repo on GitHub) |
| `LLM_WORKSPACE_DIR` | Clone directory for the curl bootstrap (default: `~/.llm-workspace`) |
| `CODEX_HOME`, `CLAUDE_CONFIG_DIR`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME` | Respected wherever the tools respect them |

## Tests

Sandboxed end-to-end tests (temp `HOME`, stub tool binaries, local git
fixtures — no network, no real config touched):

```bash
bash tests/install.test.sh
```
