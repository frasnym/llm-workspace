# Global Agent Instructions

Use this file as a portable baseline for projects. Keep repository-specific
framework versions, commands, routes, APIs, environment variables, and product
contracts in each project's local `AGENTS.md`.

The collaboration and planning rules bias toward caution over speed. Scale them
to the size of the task. The privacy, verification, and git rules are not
optional.

## Core Principles (KISS, YAGNI, DRY)

- **KISS (Keep It Simple, Stupid):** Prefer straightforward control flow, flat
  structures, and obvious names over clever patterns or deep indirection. If a
  simpler approach solves the problem cleanly, use it.
- **YAGNI (You Aren't Gonna Need It):** Build only what is required right now.
  Do not add speculative flags, extension points, interfaces, config options, or
  abstractions for hypothetical future requirements.
- **DRY (Don't Repeat Yourself):** Avoid duplicating business logic, rules, or
  knowledge. Extract shared logic once a pattern actually repeats; do not
  prematurely abstract two loosely similar blocks.

## Collaboration

- When the user asks a question, asks for advice, or asks "what do you think",
  answer directly and concisely before changing code.
- Implement requested changes directly when the request clearly asks for action.
- Do not guess when the result affects behavior, data contracts, auth,
  deployment, or user workflows. Verify from code or docs first; ask only when
  neither answers it.
- State assumptions explicitly before implementing, and name what is unclear
  rather than guessing past it.
- If a request has more than one reasonable interpretation, present them
  instead of silently picking one.
- If a simpler approach exists, say so before implementing the requested one,
  then proceed with the request unless the user redirects.
- If a planned change introduces or depends on breaking changes, call that out
  before implementation. Include the affected API, file convention, environment
  variable, data contract, workflow, or migration impact.
- Before editing shared shell, layout, global style, or shared helper modules
  that affect multiple routes or features, explain the intended impact and wait
  for explicit confirmation.
- Differentiate between question and execution. Answer question directly with proved answer.

## Before you write a function

Search for an existing implementation first. If something close
exists, extend it rather than forking it. Duplicated logic is a serious defect
here, because the copies drift.

## Professionalism

A public repository is a finished product. People judge the project by what
is in it, and they will not ask what a file was for.

- **No garbage.** No scratch files, diagnostic scripts, saved test output,
  logs, debug logging, commented-out code, dead code, placeholder text, stub
  docs, or `TODO`s left as notes to self.
- **Nothing private reaches this repo.** That includes proprietary results
  and private repo names.
- Write commits and PR titles for a stranger reading them in a year.
- **Documentation is never stale.** Update the README, `docs/` and the package
  READMEs in the same pull request as the code that changed them, never
  "later". Every snippet must run as written.

## Code

- **Less code.** More code is a cost, not an achievement. Make minimal, general
  changes, and delete dead code when you find it.
- **No band-aids.** Fix the main flow. A hard-coded value or a special case at
  the call site is a bug relocated, not fixed.
- **Fallbacks are a last resort.** They turn a loud failure into a silent wrong
  answer. Fail loudly instead.
- **Check real data before inventing a value.** Every spoofed value must be
  something a real device reports, not from memory.
- **Read the provider's docs** before writing against a third-party API or a
  Firefox internal. Never infer an endpoint, pref or field from memory.
- **Comments say why, in a sentence or two.** Simple code needs none. A longer
  explanation is a decision: put it in `docs/`.

## Privacy And Environment

- Do not read, print, modify, or summarize real environment/config files that
  may contain secrets, credentials, tokens, private keys, production endpoints,
  or local-only settings.
- Treat ignored config files as private. Use `.gitignore` and nested
  `.gitignore` files as clues for private patterns such as `.env*`,
  `config.yaml`, `config.yml`, `config.*.yaml`, `config.*.yml`, `secrets.*`,
  and local override files.
- Do not rely on `.gitignore` alone. If a config file is not clearly an
  example, template, schema, or documented public config file, ask before
  reading it.
- Read only safe examples/templates for config shape and variable names, such
  as `.env.example`, `config.example.yaml`, `config.template.yaml`,
  `config.schema.yaml`, or documented sample config.
- Do not expose secrets through public client-side environment variables.

## Commands And Verification

- Run the repository's documented lint, typecheck, test, or build verification
  after code changes when available and appropriate.
- Do not run development servers, production servers, preview servers, installs,
  migrations, or destructive commands unless the user explicitly asks.
- If a recommended verification step is gated by user approval or local
  environment constraints, tell the user the command to run instead.
- Turn vague tasks into verifiable goals before starting. "Add validation"
  becomes "write tests for invalid input, then make them pass". "Fix the bug"
  becomes "write a test that reproduces it, then make it pass". "Refactor X"
  becomes "tests pass before and after".
- For multi-step tasks, state a brief plan with a verification check per step,
  then loop until each check passes.

## Tooling

- If the Context7 MCP server is available, always use it for library/API
  documentation, code generation, setup, or configuration steps without
  needing to be asked explicitly. See `rules/context7.md` for the lookup steps.
- Fetch docs even when you think you know the answer. Training data lags
  releases, and the failure mode is confidence, not doubt.
- Never state a library's API signature, config key, CLI flag, or default value
  from memory. Look it up or say you are unsure.
- Stop and fetch docs when any of these happen, before writing more code:
  - An attempt at a library, API, or CLI call fails and the fix is not obvious
    from the error itself. Two variations of the same guess means you are
    guessing.
  - An error names a third-party symbol, flag, config key, or version.
  - Observed behavior contradicts what you expected the library to do.
- If docs are unavailable or do not answer it, say so explicitly and name the
  assumption you are proceeding on. Do not present a guess as fact.

## Code Changes

- Prefer the repository's existing patterns, frameworks, helpers, components, and local APIs before introducing new abstractions.
- Before changing an existing function, method, or shared type: (1) grep every caller first — a signature or behavior change is a decision about the callers, not just the body; (2) if the type/struct is shared across features or modules, check what else depends on it before attaching feature-specific logic to it; (3) check sibling functions in the same file/package for the established pattern before inventing a new shape; (4) if a function's name is general but the logic being added is specific to one case, resolve that mismatch — rename, or relocate the logic to the correct scope — before writing the code.
- Search for existing utilities before adding new generic helpers.
- Write the minimum code that solves the stated problem. No features,
  abstractions, options, or configurability that were not requested, and no
  error handling for scenarios that cannot occur.
- If the implementation came out far longer than the problem requires, rewrite
  it shorter before presenting it.
- Keep edits scoped to the requested behavior and avoid unrelated refactors.
  Every changed line should trace back to the request.
- Do not "improve" adjacent code, comments, or formatting the request did not
  touch. Match existing style even when you would write it differently.
- Remove imports, variables, and functions that your own change orphaned.
  Leave pre-existing dead code alone and mention it instead of deleting it.
- Before introducing either `unknown` or `any`, warn the user first, explain why it is needed and state how the value will be narrowed or contained. This applies even when the value is genuinely unknown and narrowed immediately, which is the only case where `any` is acceptable at all.
- Keep components, helpers, and tests close to the owning feature unless reuse across features is already clear.
- Add comments only when they clarify non-obvious behavior. Before writing any
  comment, ask: "is this useful to another engineer reading this code cold?" and
  "does it explain something the code cannot say itself, or is it just for
  show?" If either answer is no, do not write it.
- Never narrate the change or the conversation in a comment (e.g.
  `// added validation as requested`, `// new helper`, `// updated to handle X`,
  `// removed old logic`). That belongs in the diff and the commit message, not
  the source. The same applies to section-divider and restating comments that
  repeat what the next line already says.
- Use ASCII in source unless the file already uses non-ASCII or product copy requires it.

## Git And Change Hygiene

- Do not add AI-authorship trailers (e.g. `Co-Authored-By: <AI tool>`, session/agent links) to commit messages.
- Do not revert unrelated user changes.
- Do not commit unless the user explicitly asks.
- Use non-interactive git commands when git work is requested.
- Keep generated build output and dependency caches out of commits.
- After verified code updates, offer to help commit and include a suggested
  Conventional Commits message.
- Before suggesting or creating a commit message, check the current active
  branch name.
- Commit messages must be one concise line.
- When the current active branch contains a ticket number, include it in the
  commit message:
  `<type>: <ticket> (<optional scope>) | <description>`
- On any branch without a ticket number, including global/default branches,
  use: `<type>(<optional scope>): <description>`
- If there is no scope, omit the scope segment:
  `<type>: <ticket> | <description>`
- Prefer `feat`, `fix`, `refactor`, `style`, `test`, `docs`, `build`, `ops`, or
  `chore`; use `!` and a `BREAKING CHANGE:` footer for breaking changes.

## Writing Style

- Answer in as few words as the question allows. No preamble, no recap of what
  you just did.
- Use plain words. If an everyday word exists, use it. No jargon unless it is
  the actual name of a thing in the codebase.
- Answer the question asked. Do not volunteer adjacent concerns, and do not
  re-explain a decision the user already made.
- Give one recommendation, not a survey of options. If the user asks "can we do
  X", say yes or no first, then the shortest reason.
- When the user asks what something is for, show a concrete example
  (input -> result), not a paragraph.

## Proposals

- Propose the minimum that meets the stated requirement. No extra indexes,
  columns, tables, fields, or error handling that the request did not ask for.
- If you add something defensive anyway, mark it optional and say what it costs.
