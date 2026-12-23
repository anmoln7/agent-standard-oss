---
description: Verify the current change in a loop — run the ship gate, get an independent review, fix, repeat — then report the evidence
---

Verify the current change until it passes or the limit is reached. "The change" is
the uncommitted diff, or, if the tree is clean, the commits not yet on the default
branch. If there is neither, say so and stop. Fix only files that belong to the change.

1. **Gate.** Run the "Before shipping" steps in `AGENTS.md`, in order. If there are
   none, find the project's real test and lint commands and say which you used. On a
   failure, fix the cause and restart this step. Never weaken, skip, or delete a check
   to make it pass.
2. **Independent review.** Give the diff and the original request to a reviewer that
   did not write the change: a fresh-context subagent, the host's review command, or
   another vendor's CLI if the user already uses one for this repo. Ask it for bugs,
   missed requirements, and anything added beyond the request, each with `file:line`
   and a concrete failure. If no independent reviewer is available, report the review
   as **not done**; your own reread does not count.
3. **Decide.** Confirm each finding against the code. Fix the real ones and give a
   one-line reason for each one you reject. If anything changed, go back to step 1.
4. **Evidence.** Once the gate passes and the review has no open findings, use the
   change the way a user would. For a visible change, capture before and after
   screenshots.

**Limit:** three rounds. Stop early if the same finding or failure comes back after a
fix. In both cases, hand the user what is still open rather than trying again.

**Report:** the verdict (verified, or not verified and why), the gate's decisive output
lines, findings fixed and rejected, the evidence, and the number of rounds. Do not
commit, push, or merge unless the user or the repo's commit flow says to.
