---
description: Verify the current change in a loop — run the ship gate, get an independent review, fix, repeat — then report the evidence
---

Verify the current change until it passes or the limit is reached.

**The change** is every commit not yet on the remote default branch, plus uncommitted
edits and new untracked files that belong to the task. On the default branch itself,
that means unpushed commits. With no remote, compare with the local default branch; on
that branch, use the uncommitted work, or the last commit if there is none. List the
files first; if there are none, say so and stop. Edit another file only to repair
something the change broke or left out of date. Leave everyone else's work alone.

**Live effects.** This applies to every step, and to the reviewer. Before running any
command, including one listed in `AGENTS.md`, read what it does: follow the script it
calls, its pre/post hooks, and what the repo's docs say about it. `npm test` may send
email, deploy, or write live data. If it does, or you can't tell, don't run it. Use a
dry run, or a fake kept in a temp folder outside the repo, and report the swap.

One **round** is steps 1 to 4. Any fix ends the round and starts the next at step 1.

1. **Gate.** Run the "Before shipping" steps in `AGENTS.md`, in order. If there are
   none, find the project's real test and lint commands and say which you used. Fix the
   cause of a failure; never weaken, skip, or delete a check to make it pass. If a
   failure has nothing to do with the change, confirm that, leave it, and report it.
   Then run `"${CLAUDE_PLUGIN_ROOT}/bin/fake-green" <base>`, with the commit the change
   starts from. Undo each finding, or put it in the report with the reason it is right.
2. **Independent review.** Give the diff, the original request, and the live-effects
   rule to a reviewer that did not write the change: a fresh-context subagent, the
   host's review command, or another vendor's CLI if the user already uses one for this
   repo. The reviewer is read-only. Ask for bugs, missed requirements, and anything
   added beyond the request, each with `file:line` and a concrete failure. If no
   independent reviewer is available, the review is **not done**; your own reread does
   not count.
3. **Decide.** Confirm each finding against the code. Fix the real ones and give a
   one-line reason for each one you reject.
4. **Use it.** Use the change the way a user would, following the repo's own steps for
   running it (a verify skill, a script, `AGENTS.md`) if it has them. A bug found here is a finding: fix
   it. For a visible change, capture a screenshot, and one of the old version if you can
   get it without touching the working tree (the live site, or a copy of the old commit
   in a temp folder).

**Limit:** three rounds. Stop early if the same finding or failure comes back after a
fix. In both cases, hand the user what is still open rather than trying again.

**Verdict:** *verified* only if, in the last round, every gate step passed (or a
substitute that tests the same thing did), the review was done with no open findings,
and step 4 worked. Otherwise it is *not verified*, with the reason.

**Report:** the verdict, the gate's decisive output lines, anything skipped or swapped
for a fake, unrelated failures, findings fixed and rejected, the evidence, and the
number of rounds. Do not commit, push, or merge unless the user or the repo's commit
flow says to.
