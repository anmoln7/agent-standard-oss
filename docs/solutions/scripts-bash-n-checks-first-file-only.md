---
module: scripts
tags: [bash, syntax-check, ship-gate, silent-failure]
problem_type: gotcha
date: 2026-12-21
---

## Problem

The documented syntax gate, `bash -n bin/* install.sh ...`, exited 0 even when a
script in the list had a syntax error.

## Cause

`bash -n a b c` runs bash on `a` alone; `b` and `c` become its positional
arguments. Only the first file is ever parsed. `shellcheck` does accept a list,
which makes the two commands look interchangeable.

## Fix

Loop, and stop on the first failure:

```bash
(for f in bin/* install.sh; do bash -n "$f" || exit 1; done)
```

The parentheses keep `exit` from closing an interactive shell. Prove any gate by
breaking a file that is not first and checking that it fails.
