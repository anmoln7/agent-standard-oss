---
module: bin
tags: [bash, pr-approve, pr-risk, gh, ordering, worktree]
problem_type: bug
date: 2026-12-23
---

## Problem

`pr-approve` taught `pr-risk` a pattern even when the merge failed. Two approvals make a
pattern auto-merge, so two failed merges could let `land-safely` merge that kind of change
unreviewed.

## Cause

It recorded the approval and then tried the merge. When the PR lookup failed it also fell
back to the local diff, so a mistyped PR number taught it the current branch.

## Fix

Act first, record second, and record only what happened. No PR found means stop.

`gh pr merge --delete-branch` exits nonzero after a merge that worked if the local branch
is checked out in another worktree. On failure, ask GitHub for the PR's state before
calling it a failed merge.

Regression-pinned by `tests/run-tests.sh` ("a refused merge teaches nothing" / "a merge
counts even when gh could not delete the branch").
