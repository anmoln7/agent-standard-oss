---
description: Audit the whole repo for slop — list what to delete, with evidence — and change nothing until the user approves
---

Audit this repo for slop and return a deletion list. This pass is read-only: edit no
file, and run no command that writes, installs, deploys, or sends.

**Slop** is code that looks plausible but costs more than it gives. Look for:

1. **Plausible but wrong:** right types, wrong answer at the edge cases.
2. **Over-engineered:** a wrapper, option, or abstraction with one caller or one value.
3. **Convention-blind:** a second way to do what the repo already does.
4. **Hallucinated APIs:** calls the installed version does not have.
5. **Defensive:** a caught and dropped error, a check for a value that cannot occur.
6. **Cargo-cult:** a retry, cache, or async wrapper with nothing that needs it.
7. **Leftovers:** unused code, files, and dependencies, comments that restate the code,
   tests that cannot fail.

**Steps**

1. **Set the scope.** Read `AGENTS.md` and `docs/solutions/`. List the tracked source
   areas with `git ls-files`; skip vendored and generated code. Code named there as
   deliberate, frozen, or a workaround still in force is not slop.
2. **Search every area** for all seven types. One area at a time is fine. If you split
   the work, give each worker one area and don't let workers start their own. The step
   is done when every area is marked searched or skipped, with a reason.
3. **Try to disprove each finding.** Open the code, then search the whole repo for its
   callers, including config, scripts, tests, docs, and names built from strings. Read
   the commit that added it. If other repos or users may call it, ask rather than
   recommend deletion. Drop what does not survive.

**Report**, largest safe win first:

- One row per finding: number, type, `file:line`, evidence, action (delete, simplify,
  or ask), lines removed, and what could break.
- Total lines per type, and what share of the source that is.
- Areas skipped, and findings you could not settle.
- Bugs or larger wins you noticed, in a separate list. They are not deletions.

A short list is a valid result; never pad it. Then **stop** and ask which numbers to
apply. After approval, apply only those, in small groups, and run the "Before shipping"
steps in `AGENTS.md` after each group. If a group fails, undo your edits for that group
only and report it. If the same type keeps turning up, propose a rule or an automated
check for it.
