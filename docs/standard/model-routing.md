# Model routing (multi-model setups)

The full text of [STANDARD.md §8](../../STANDARD.md#8-model-routing-multi-model-setups). Other § numbers refer to
sections of `STANDARD.md`.

If more than one model or agent CLI is available, keep a small ranking table of
the models you use, scored on three axes: **cost**, **intelligence** (how hard a
problem it can be handed unsupervised), and **taste** (UI/UX, code quality, API
design, copy). The table is *config* — keep it private and current. This section
is the policy for using it.

- **Defaults, not limits.** The agent has standing permission to escalate: if a
  cheaper model's output doesn't meet the bar, rerun the work with a smarter model
  without asking. Judge the output, not the price tag — escalating costs less than
  shipping mediocre work.
- **Tie-break order.** For anything that ships: intelligence > taste > cost. Cost
  is a tie-breaker only.
- **Route by task.** Bulk/mechanical work (clear-spec implementation, migrations,
  data analysis) → the cheapest capable model. Anything user-facing (UI, copy, API
  design) → a high-taste model. Reviews of plans and implementations → the
  strongest models available, ideally including a second model from a different
  vendor as an independent perspective.
- **Escalation runs both ways.** Route by the step, not the task around it.
  Schema-bound steps (picking a tool, filling its arguments, extracting a field,
  updating workflow state) reward adherence to a contract, not depth of reasoning. A smaller model often holds a
  schema more tightly, and in a loop its brevity compounds into real savings. (This is
  reasoning, not a benchmark result; measure it on your own workflow.) Keep
  the strong model where an error propagates: the initial decomposition, the final
  synthesis, anything every later step depends on. Where the routing is unclear,
  prefer the smarter model per the tie-break order.
- **Dial reasoning effort, don't drop to a weaker model.** A strong model at a
  *lower* reasoning setting is often both smarter and cheaper than a smaller model
  at full effort, because a model that isn't capable enough burns tokens failing.
  Avoid "max fan-out" modes that spawn sub-agents recursively at top effort: the
  multiplier, not the per-call price, is what empties a budget.
- **Find the effort level by replaying your own work.** Take about ten finished tasks
  that ran at high effort, of different kinds. Rerun each from its original commit and
  prompt, in a scratch copy with no live effects, at low, medium, and the original
  level. Change only the effort. Grade with the task's own checks first, then a reviewer
  who isn't told which level produced which result. Count retries and human fixes as
  cost. For each kind of task, default to the lowest level that holds up, and write that
  in your ranking table. One run per level is a hint, not proof: repeat the close calls,
  and redo the comparison when the model changes.
- **Cross-vendor via CLI wrapper.** When a harness's subagent/model parameter only
  takes its own vendor's models, reach the other vendor through its CLI: spawn a
  thin wrapper agent whose only job is to write a self-contained prompt, run the
  other CLI non-interactively (read-only sandbox for reviews), and return just the
  result. Prefer token-efficient CLIs over MCP servers for this — measure a tool's
  agent ergonomics before adopting it.
- **The orchestrator is the scarcest resource.** In an orchestrator/worker setup,
  the top model plans, decomposes, and synthesizes, and hands off execution that
  is sizeable and independent. Small or tightly coupled work it does itself:
  every subagent re-reads the context and reports back, so delegating a handful
  of tool calls costs more than making them. Pin role subagents with one-line
  charters: a strong-reasoning worker for architecture and hard debugging
  ("return a concise conclusion the orchestrator can act on") and a cheap fast
  worker for mechanical edits ("execute efficiently"). Set reasoning depth with
  the effort setting, not with "think harder" prose. Protect the orchestrator's
  own provider more conservatively than the workers': a worker failure reroutes;
  an orchestrator budget failure strands the whole session.
- **A second vendor is a peer, not a rubber stamp.** Treat a strong
  different-vendor agent as a peer senior engineer with a different perspective —
  delegate whole problems to it, not just review passes.
- **Watch quota, not just cost.** On subscription plans the binding constraint is the
  remaining pool in each vendor's quota, not per-token price. Route against *live
  quota %*: stack subscriptions across vendors, keep the premium model's remaining
  budget for the high-taste work nothing else does as well, and pace usage against
  each plan's reset window. Because routing is config, swapping the default when a
  pool runs out is a one-line change.
- **High-stakes decisions: consult blind, then synthesize.** Task two strong
  models (ideally different vendors) on the same problem in parallel *without
  showing either the other's answer*, then synthesize the best of both. Blind
  parallel consultation avoids anchoring; a sequential second opinion inherits the
  first answer's frame. For code, have two agents build it separately, then give both
  versions, labeled only A and B, to a reviewer on another model. This costs at least
  twice as much, so keep it for changes that are hard to undo.
- **Review with a different model than the one that built it.** The same model tends to
  miss the same things twice. For `agent-review`, set `AGENT_REVIEW_MODEL`.

A worked, harness-specific setup for all of this is in
[`examples/orchestration-workflow.md`](../../examples/orchestration-workflow.md).
