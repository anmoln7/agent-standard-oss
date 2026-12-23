# Knowledge succession (skill libraries)

The full text of [STANDARD.md §11](../../STANDARD.md#11-knowledge-succession-skill-libraries). Other § numbers refer to
sections of `STANDARD.md`.

`AGENTS.md` (§1) and the fix log (§2) cover a repo's day-to-day operating
knowledge. Some repos also carry knowledge that lives only in one person's
head — the debugging instincts, the settled arguments, the unwritten rules
nobody documented because the senior engineer just *knew* them. When that
knowledge needs to survive the person, or needs to run on a cheaper model than
the one that holds it today, generalize it into a **skill library**
(`.claude/skills/<name>/SKILL.md` or the harness-equivalent path) instead of
letting it stay tacit.

A skill library is a compiled artifact in the same sense as §2's "compile,
don't retrieve": it is the settled output of someone's tacit judgment, written
once so a reader gets the answer directly instead of re-deriving it from raw
history, Slack threads, or trial and error. A library that just links out to
source material without stating the settled rule has not actually succeeded
the knowledge — it has relocated the retrieval step.

- **Discover before you write.** Read the repo like an incoming engineer
  first — history, docs, tests, CI, the trail of reverted or abandoned
  attempts — then ask a small, bounded number of questions for what the repo
  genuinely cannot tell you (the hardest live problem, the unwritten
  discipline rules, who the audience is and what they don't know). Fold the
  answers into the library; don't author from assumption.
- **One skill, one topic — no duplicate homes for a fact.** Split a library by
  concern (architecture, debugging, config, domain reference, validation
  discipline, the hardest live problem as its own guided runbook) rather than
  one sprawling file. Each skill states when *not* to use it and which sibling
  to use instead, so a loader doesn't have to guess.
- **The description is the routing contract.** A skill's frontmatter
  description is all a loader sees before deciding to read it. State *what*
  the skill does, *when* to use it (the trigger phrases someone would actually
  say), and what distinguishes it from siblings — and never summarize the
  workflow itself, or the loader follows the summary and skips the body.
  Debug accordingly: a skill that doesn't fire has a description problem; a
  skill that fires and produces the wrong output has a body problem.
- **Invocation is a cost decision: put each skill in the cheapest tier that meets
  its activation need.**

  | Tier | How it fires | Resident cost |
  | --- | --- | --- |
  | **Referenced** — read at the point of use, nothing stored | you name the path | none |
  | **Saved** — checked into the repo, invoked by name | you name the skill | none |
  | **Auto-firing** — description is loaded every session | unprompted, on a description match | ~50–280 tokens per skill, **on every message** |

  A skill needs the top tier only if the agent must reach it *without being asked*.
  The bottom tiers cost something else: the human must remember the skill exists.
  When by-name skills multiply past that, add one router skill that names the
  others and says when to reach for each. The router, not the whole library, earns
  auto-firing.
- **The auto-fire budget is small.** Treat well under a hundred auto-firing skills
  per agent as a working ceiling, not a measured one. Each description dilutes the
  rest and competes with every file read and tool result, long before the context
  window is full. Count them, and know what each one is buying.
- **Don't bid for attention in the description.** A missed match is *silent*, so the
  tempting fix is to pad the description with shouted trigger and skip conditions.
  That costs tokens on every message and competes with the repo's own instructions.
  If a skill doesn't fire, sharpen the trigger phrase, narrow the scope, or demote it
  to by-name invocation behind a router.
- **Lean body, deep references.** Keep the skill file short enough to load
  cheaply; move rarely-needed detail into reference files linked one level
  deep (no chains), each with an explicit "read this when …" trigger. Push
  anything deterministic into a script the skill invokes rather than prose
  the model re-derives. Don't re-teach what the model already knows — every
  paragraph must carry knowledge specific to this repo or this person.
- **Test the trigger, not just the content.** Before calling a skill done,
  pose the task in the words a user would use, without naming the skill, and
  check it fires — then pose a neighboring task and check it doesn't. A
  library whose skills only load when invoked by name has failed at
  succession: the person who knew which file to open is exactly who's gone.
- **Ground truth only.** Every command, flag, path, and claim gets verified
  against the repo before it's written down — a wrong runbook is worse than
  no runbook, because it's trusted. Unproven or open items stay explicitly
  labeled as such; nothing in the library may contradict `AGENTS.md` or route
  around this standard's ship gates.
- **Provenance and re-verification.** Date-stamp anything that can drift
  (config defaults, flag lists, tool versions) and give each skill a one-line
  command that re-checks it. A skill without a re-verification path decays
  into the exact stale-instruction problem §1 exists to prevent.
- **Write-scope discipline.** A skill-authoring pass writes only inside the
  skills directory; it doesn't mutate the rest of the repo. Keep the authoring
  and review passes separate — author, then have an independent pass check
  facts, check for contradictions between skills or with `AGENTS.md`, and
  check that a zero-context reader could actually follow each one.

This is expensive relative to a normal `AGENTS.md` update, so reserve it for
knowledge that is genuinely at risk of being lost or that must run on a
materially cheaper model than the one that holds it — not as the default way
to document a repo.
