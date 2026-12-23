# Deploy-account hygiene (multi-account setups)

The full text of [STANDARD.md §7](../../STANDARD.md#7-deploy-account-hygiene-multi-account-setups). Other § numbers refer to
sections of `STANDARD.md`.

If you deploy across **more than one account** on a host (Vercel, Netlify, Fly, Cloudflare,
etc.), the CLI usually keeps **one** account logged in at a time, and the account that owns
a deployment is **independent of the git remote owner**. Deploying under the wrong account
fails ("Could not retrieve Project Settings") or, worse, deploys to the wrong project.

Rules for any agent about to deploy:

1. **Never run a bare deploy command.** Run an account-check first that compares the current
   CLI login against the account this repo requires, and only then deploy. A tiny
   `deploy-check` wrapper that reads the required account from the repo's `AGENTS.md` and
   diffs it against the active login pays for itself.
2. **Never infer the account from the git remote.** Read the `> **Deploy:**` line in
   `AGENTS.md`, or cross-check the linked project's org id against a maintained
   account→repo map.
3. **The deploy link is not always at the repo root.** Some projects link the deploy config
   from a subdirectory. If the root has none, find the real one
   (`find . -path '*/.vercel/project.json'`, adjust per host) and run deploy commands **from
   that directory**, otherwise the CLI silently uses whatever account is logged in.
4. **Prefer stored tokens over interactive login.** A per-account token (e.g. from the OS
   keychain / a secrets manager) lets deploys run headless with `--token` and avoids
   flipping the global CLI session to the wrong account. The fix for a wrong-account error
   is the *correct account's token*, not a bare `login` that mutates global state.

5. **A red preview check must mean something.** A host that builds every push fails
   docs-only PRs for reasons unrelated to them (a removed secret reference, a commit
   author who isn't on the host's team), and a check that is always red trains everyone
   to merge past red. Skip builds for docs-only commits (on Vercel, `vercel.json`:
   `"ignoreCommand": "git diff --quiet HEAD^ HEAD -- . ':(exclude)*.md' ':(exclude)docs/'"`
   — exit 0 skips, any error still builds), and fix a check that fails on every PR
   instead of learning to read past it. A commit author missing from the host team is
   an account problem (rule 2), not a code one.

If the account-check reports a mismatch, stop and switch accounts. Do not guess your way
through auth.

> Keep the concrete account↔repo map (emails, org ids, domains) in a **private** file or a
> secrets manager, not in this public standard. This section is the *policy*; your account
> list is *config*.
