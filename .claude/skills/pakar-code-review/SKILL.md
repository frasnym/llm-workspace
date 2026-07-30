---
name: pakar-code-review
description: Use when reviewing PRs, branches, or pasted diffs. User says "review this PR", "code review", "review diff", "pakar review". Defensive code review — failure safety, system fit, integration risk, observability.
---

# Pakar Code Review

Read `code-reviewer.md` from project root. Dispatch a `general-purpose` subagent using it as the reviewer playbook.

## Usage

1. Read `code-reviewer.md` (project root) — contains full defensive review playbook
2. Fill template: repo, branch, diff, PR number, Jira key
3. Dispatch `general-purpose` subagent with playbook content as instructions
4. Relay findings to user

## Key rules

- Ground every claim with `file:line@<sha>`, ADR, or incident learning
- Solution-first: each finding leads with concrete recommendation
- Target 1–3 findings; never more than 5
- Pre-emit checklist: introduced in THIS diff? correct line? confidence ≥80%?
- No findings → short "what changed + why clean" paragraph + verdict

## Auto-skip

Skip if: generated-only | version-bump-only | whitespace/comment-only | title has `[skip-review]`/`[trivial]`/`[bot]`. Override: `approved · force`.