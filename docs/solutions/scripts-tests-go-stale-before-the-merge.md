---
module: bin
tags: [bash, land-safely, crew, merge, race, rebase]
problem_type: bug
date: 2026-12-30
---

## Problem

`land-safely` could merge a change that broke `main`, although its tests had passed. A
refused `git push` did not stop it either, so it could merge an older version of the branch.

## Cause

It rebased and tested first, then spent up to ten minutes on the review, then merged
without looking at `main` again. With several `crew` agents running, another change often
lands in between. The push was wrapped in `run`, which ignores the exit code.

## Fix

Look again right before the merge. If `main` moved, rebase, test, and push, up to three
times, then leave the PR for a human. Merge with `--match-head-commit`, so GitHub refuses
any commit other than the tested one. A gap of a second or two remains between the last
look and the merge; only a merge queue on the server closes it.

Regression-pinned by `tests/run-tests.sh` ("main moved: the change is tested again on top
of it" / "passes alone, fails with what landed: the run fails").
