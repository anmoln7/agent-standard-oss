---
module: bin
tags: [bash, stderr, exit-code, fail-open, race, pr-risk, absence-check, wt]
problem_type: bug
date: 2026-12-24
---

## Problem

Three scripts gave their most reassuring answer when they could not look at all:

- `pr-risk classify <bad base>` said `routine`, the verdict that auto-merges.
- `absence-check 'foo('` said `NOT_FOUND`; `grep` had rejected the pattern.
- `wt` treated a worktree still being created as clean and idle, and handed it out twice.

## Cause

Each ran a command with `2>/dev/null` and tested only whether the output was empty. A
command that fails prints nothing, so "it broke" and "there is nothing there" looked the
same, and in all three "nothing there" was the good news.

`wt` had a second cause: it checked that the claim file was absent, then created it. Two
callers can both pass the check before either creates the file.

## Fix

Check the exit code before reading anything into empty output:

```bash
is_clean() { local out; out="$(git -C "$1" status --porcelain 2>/dev/null)" && [ -z "$out" ]; }
```

Claim with a step that does the check and the creation at once: `mkdir "$dir"`, or
`( set -C; : > "$file" )`. Both fail if someone else got there first.

When adding a check, ask what it prints if the command inside it fails, and test that case.
Related: [`scripts-gates-need-explicit-exit-checks.md`](scripts-gates-need-explicit-exit-checks.md).
