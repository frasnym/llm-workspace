---
name: pakar-code-review
description: Use when reviewing PRs, branches, or pasted diffs. User says "review this PR", "code review", "review diff", "pakar review". Defensive code review — failure safety, system fit, integration risk, observability.
---

# Pakar Code Review

Read `code-reviewer.md` from project root. Dispatch a `general-purpose` subagent using it as the reviewer playbook.

## Usage

1. Read `code-reviewer.md` (project root) — contains full defensive review playbook
2. Dispatch `general-purpose` subagent with playbook content as instructions
3. Emit the Turn-1 plan and wait for approval
4. After approval, acquire the diff using the routing below
5. Fill template: repo, branch, diff, PR number, Jira key
6. Execute the approved review and relay findings to user

## Bitbucket PR retrieval

For a Bitbucket pull-request URL:

1. Parse `<workspace>`, `<repository>`, and `<pr-number>` from the URL.
2. Create a fresh temporary output directory.
3. Run:

   ```bash
   tools/fetch-bitbucket-pr.sh <workspace> <repository> <pr-number> <output-directory>
   ```

4. Treat retrieval as successful only when `pr.json`, `pr.diff`, and
   `diffstat.json` exist and are non-empty.
5. Pass those artifacts to the reviewer as the factual PR inputs.

The tool reads `ATLASSIAN_USER_EMAIL` and `ATLASSIAN_API_TOKEN` from the
process environment. Never read, print, log, place in URLs, or include their
values in review output. Do not pass credentials as command-line arguments.

If the tool fails:

1. Do not retry with hand-written `curl` or Git authentication commands.
2. Use `tool_search` to discover an installed, connected Bitbucket MCP that can
   read PR metadata, diff, and changed files.
3. Use only read-only MCP operations and pass their results to the reviewer.
4. If no suitable MCP is available, report the non-secret failure and stop.

## Key rules

- Ground every claim with `file:line@<sha>`, ADR, or incident learning
- Solution-first: each finding leads with concrete recommendation
- Target 1–3 findings; never more than 5
- Pre-emit checklist: introduced in THIS diff? correct line? confidence ≥80%?
- No findings → short "what changed + why clean" paragraph + verdict

## Auto-skip

Skip if: generated-only | version-bump-only | whitespace/comment-only | title has `[skip-review]`/`[trivial]`/`[bot]`. Override: `approved · force`.
