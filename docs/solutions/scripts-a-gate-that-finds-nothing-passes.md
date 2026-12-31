---
module: bin
tags: [bash, land-safely, gate, verify, silent-failure]
problem_type: bug
date: 2026-12-30
---

## Problem

`land-safely` merged a change that failed the repo's own checks. The checks were never run,
and nothing said so.

## Cause

It looked for npm scripts named `test`, `typecheck` and `lint`. This standard tells repos to
keep one `verify` gate, and shell projects keep a `check.sh` or `tests/run-tests.sh`. None of
those matched, and finding nothing to run counted as a pass.

## Fix

Run every gate it can find under those names. When it finds none and the change is more than
prose, hold the PR for a human.

The general rule: a gate has three answers, not two. "Nothing to run" is not a pass.

Regression-pinned by `tests/run-tests.sh` ("a failing check.sh stops the run" / "code in a
repo with no checks waits for a human").
