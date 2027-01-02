# agent-standard-oss: Agent Guide

A house standard (spec + bash scripts + templates) that keeps AI-agent instruction
files honest and single-sourced. This repo eats its own dog food: this file follows
the skeleton in [STANDARD.md §1](STANDARD.md#1-one-source-of-truth).

## Architecture

- `STANDARD.md` — the spec. Eleven numbered sections; everything else serves it.
- `docs/standard/` — the full text of §7, §8, and §11, which only some repos need.
  `STANDARD.md` keeps each heading, the core rule, and a pointer.
- `bin/` — standalone bash scripts, no runtime deps. Each is self-contained except
  `land-safely`, `pr-approve`, and `crew`, which call sibling scripts via their own
  resolved directory (`SELF_DIR`), never via `PATH`. `adopt` (the onboarding wizard)
  also resolves `../templates` the same way, so `bin/` must stay next to `templates/`.
  `sync-version` and `doc-gate-check` are maintainer scripts (not user-facing
  commands): the first derives the version from the root `VERSION` file into the
  plugin manifests and README pin; the second pins the commands documented below
  to the CI steps that run them.
- `VERSION` — single source of truth for the release version; `bin/sync-version`
  writes it into every plugin manifest (`.claude-plugin/`, `.codex-plugin/`,
  `.cursor-plugin/`) and the README CI-example pin.
- `templates/` — files users copy into their repos (hooks, gitignore, fix-log
  example, acceptance-criteria contract).
- `examples/AGENTS.md` — a worked example for a fictional repo; keep it in lockstep
  with the skeleton in STANDARD.md.
- `tests/run-tests.sh` — plain-bash tests; no bats, no framework.
- `action.yml` — the repo doubles as a composite GitHub Action that runs
  `adopt --check` in a consumer's checkout; CI dogfoods it (`uses: ./`).
- `install.sh` — the `curl | bash` one-liner; must stay fully non-interactive
  (stdin is the pipe) and touch nothing outside `$HOME`.
- `.claude-plugin/` + `commands/` — the repo is also a Claude Code plugin
  (`/agent-standard:adopt`, `/agent-standard:check`, `/agent-standard:verify`,
  `/agent-standard:slop-audit`);
  commands that need the scripts use
  `${CLAUDE_PLUGIN_ROOT}/bin/`. `.codex-plugin/` and `.cursor-plugin/` are the
  same plugin's manifests for Codex and Cursor — one `commands/` + `bin/` source,
  three host front-ends (the single-source rule applied to plugin manifests).
- `.github/workflows/pages.yml` + `.github/pages.css` — pandoc-built site
  (STANDARD.md + `docs/standard/` + ADOPTERS.md) deployed to anmoln7.github.io/agent-standard-oss.
- `.gitattributes` — forces LF on every text file (`* text=auto eol=lf`) so a CRLF
  checkout (e.g. Windows) can't break `bin/`, `install.sh`, or the test suite;
  CI's CRLF check backs it up.

## Commands

```bash
tests/run-tests.sh                    # the test suite (isolated HOME + temp repos)
(for f in bin/* install.sh tests/*.sh templates/hooks/scripts/*.sh templates/git/hooks/*; do bash -n "$f" || exit 1; done)
shellcheck -S warning bin/* install.sh tests/*.sh templates/hooks/scripts/*.sh templates/git/hooks/*
```

## Conventions

- bash only, no runtime deps. Target macOS *and* Linux: no GNU-only flags
  (no `grep -P`, prefer `awk`; `stat -c` needs a BSD `stat -f` fallback).
- Config over hardcoding: paths/roots come from env vars with defaults
  (`AGENT_STD_ROOTS`), never a personal path. CI greps for personal config and fails.
- Read-only by default: audit/report scripts must not mutate a repo; anything that
  writes says so in its header.

## Gotchas

The traps. (Full past-incident write-ups live in [`docs/solutions/`](docs/solutions/).)

- Scripts use `set -uo pipefail` **without** `-e` — a failing command does NOT abort.
  Anything that must gate has to check its exit code explicitly (see `gate()` in
  `land-safely`, and `docs/solutions/scripts-gates-need-explicit-exit-checks.md`).
- A `for f in ...; do check "$f" && echo ok; done` loop in CI reports only the LAST
  iteration's status. See `docs/solutions/ci-loop-swallows-failures.md`.

- Empty output from a command run with `2>/dev/null` may mean it failed, not that there
  is nothing to report. Check its exit code first. See
  `docs/solutions/scripts-no-answer-is-not-a-good-answer.md`.

## Before shipping

Run in order; a failure stops the run rather than being noted and skipped.

1. **Static** — `bash -n` parses every script and `shellcheck -S warning` is clean
   (see the exact paths in `## Commands`).
2. **Behavior** — `tests/run-tests.sh` passes.
3. **System** — `bin/adopt --check` still scores this repo 6/6, and nothing
   personal (email, org id, token, private repo name) appears in the diff.

CI enforces all three. A change is done when this gate has been run on *this*
change and its output quoted — not when the edit looks right.

## Keep in sync

- Add/rename a `bin/` script → update the README "What's in the box" tree and CHANGELOG
  (tests check both).
- Tag a release → edit the `VERSION` file and run `bin/sync-version`; it derives the
  version into all five plugin manifests (`.claude-plugin/`, `.codex-plugin/`,
  `.cursor-plugin/`) and the README "Enforce it in CI" pin. CI runs
  `sync-version --check` to catch any hand-edit that drifts from `VERSION`.
  Add a new version-carrying JSON manifest → add its path to `json_files` in
  `bin/sync-version` (a test checks it).
- Workflow `uses:` lines stay pinned to a commit SHA with a `# vN` comment (a test checks it).
- Change the AGENTS.md skeleton in STANDARD.md §1 → update `examples/AGENTS.md` and this
  file (a test checks the headings, not the text under them).
- Add/rename a STANDARD.md section → update the README "About" bullets (both lists
  link to sections by anchor, so a renamed heading breaks its link).
- Add a CI gate → mention it in CONTRIBUTING's script rules.
- Change the `shellcheck` path list in `## Commands` above → update the identical
  invocation in `.github/workflows/ci.yml`. `bin/doc-gate-check` enforces this in
  CI, so the pair cannot drift silently; add a new doc/CI command pair by
  appending a line to that script's `PAIRS`.
- Add a fix-log frontmatter field in STANDARD.md §2 → update `templates/docs/solutions/EXAMPLE-*.md`
  and `docs/solutions/` (a test checks both).
- `.gitattributes` forces LF on every text file via a blanket `* text=auto eol=lf`,
  so a new script under any path is covered automatically — no per-path pattern to add.

## Commit flow

Default: commit and push straight to `main` (per STANDARD.md §6). Branch + PR only for
risky changes. Tag releases (`vX.Y.Z`) and add a CHANGELOG entry.

When you choose between real options that a user would notice, add a line to the commit
message: `Decision: <choice>, not <other option>. Easy to undo.` If it is hard to undo, ask
first. Also say what the change costs: what got slower, what now behaves differently, what
you didn't test.
