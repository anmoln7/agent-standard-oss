#!/bin/bash
# run-tests.sh — plain-bash tests for the bin/ scripts. No deps beyond git
# (npm needed for one land-safely test; it is skipped when npm is absent).
#
#   tests/run-tests.sh          # run everything, exit nonzero on any failure
#
# Each test runs against a throwaway git repo under mktemp, with HOME overridden
# so nothing touches your real ~/.config.
set -u

BIN="$(cd "$(dirname "$0")/../bin" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"   # isolate ~/.config used by pr-risk
mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_SYSTEM=/dev/null
git config --file "$GIT_CONFIG_GLOBAL" user.name test
git config --file "$GIT_CONFIG_GLOBAL" user.email test@example.invalid
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main

pass=0; fail=0
ok(){ echo "  ✓ $1"; pass=$((pass+1)); }
no(){ echo "  ✗ $1"; fail=$((fail+1)); }

make_repo(){ # make_repo <path>  — git repo with one commit on main
  git init -q "$1" && cd "$1" || exit 1
  echo "hello" > README.md
  git add -A && git commit -qm "init"
}

# ── pr-risk: novel until learned twice ───────────────────────────────────────
echo "pr-risk:"
make_repo "$TMP/riskrepo"
git switch -qc change
echo "docs edit" >> README.md
git commit -qam "docs edit"

out="$("$BIN/pr-risk" classify main)"
[ "$(echo "$out" | tail -1)" = "novel" ] && ok "first-time docs change classifies novel" \
                                         || no "expected novel, got: $(echo "$out" | tail -1)"
"$BIN/pr-risk" learn main >/dev/null
[ "$("$BIN/pr-risk" classify main | tail -1)" = "novel" ] && ok "one approval is not enough" \
                                                       || no "one approval already made it routine"
"$BIN/pr-risk" learn main >/dev/null
out="$("$BIN/pr-risk" classify main)"
[ "$(echo "$out" | tail -1)" = "routine" ] && ok "same signatures classify routine after 2 approvals" \
                                           || no "expected routine, got: $(echo "$out" | tail -1)"

# "routine" means auto-merge, so a question it cannot answer must never get it
for bad in "classify no-such-base" "clasify main"; do
  # shellcheck disable=SC2086
  if out="$("$BIN/pr-risk" $bad 2>/dev/null)" || [ "$(echo "$out" | tail -1)" = "routine" ]; then
    no "pr-risk $bad was accepted: $out"
  else ok "pr-risk $bad fails instead of answering routine"; fi
done

# ── pr-risk: approvals made on GitHub (not via pr-approve) still teach it ────
# Fake gh: one merged held PR that added AGENTS.md, one open held PR from 2020,
# one open un-held PR. Answers by argv shape, like the real CLI's subcommands.
mkdir -p "$TMP/ghshim"
cat > "$TMP/ghshim/gh" <<'GH'
#!/bin/sh
case "$*" in
  "search prs"*--merged*)          printf 'o/held\t7\n' ;;
  "search prs"*--state=open*)      printf 'o/old\t3\t2020-01-01T00:00:00Z\t<title>\no/fresh\t4\t2020-01-01T00:00:00Z\tt\n' ;;
  "api repos/o/held/pulls/7/files"*) printf 'added\tAGENTS.md\t150\tfalse\n' ;;
  "pr view 3 -R o/old"*)           echo "land-safely: NOVEL change" ;;
  "pr view 4 -R o/fresh"*)         echo "lgtm" ;;
esac
GH
chmod +x "$TMP/ghshim/gh"
ghp(){ PATH="$TMP/ghshim:$PATH" "$BIN/pr-risk" "$@"; }
ghp sync >/dev/null
ghp sync >/dev/null   # second run must not double-count the same PR
c="$(awk -F'\t' '$2=="agent-instructions"{print $1}' "$HOME/.config/agent-standard/known-patterns.tsv")"
[ "$c" = "1" ] && ok "sync learns a held PR merged on GitHub, once" \
               || no "expected agent-instructions=1 after two syncs, got '${c:-none}'"
out="$(ghp held 7)"
echo "$out" | grep -q 'o/old#3' && ! echo "$out" | grep -q 'o/fresh#4' \
  && ok "held lists only open PRs carrying the land-safely marker" \
  || no "held output wrong: $out"

# ── pr-approve: only a merge that happened teaches the pattern ───────────────
# Two approvals make a pattern auto-merge, so a failed one must not count. Fake
# gh: MERGE picks the outcome; "undeleted" is gh exiting 1 after a real merge,
# because the local branch is checked out in a worktree and can't be deleted.
echo "pr-approve:"
mkdir -p "$TMP/apshim"
cat > "$TMP/apshim/gh" <<'GH'
#!/bin/sh
case "$*" in
  "pr view no-such-pr"*)             exit 1 ;;
  "pr view"*"--json state"*)         [ "$MERGE" = refused ] && echo OPEN || echo MERGED ;;
  "pr view"*)                        printf 'o/app\t9\n' ;;
  "pr merge"*)                       echo x >> "$HOME/merge-tried"; [ "$MERGE" = ok ] ;;
  "api repos/o/app/pulls/9/files"*)  printf 'added\tAGENTS.md\t5\tfalse\n' ;;
esac
GH
chmod +x "$TMP/apshim/gh"
make_repo "$TMP/aporigin"
cd "$TMP" && git clone -q "$TMP/aporigin" aprepo && cd aprepo || exit 1
git switch -qc unrelated && mkdir -p .github/workflows && echo x > .github/workflows/d.yml
git add -A && git commit -qm "unrelated local work"
# Runs a command at a real terminal and types $TYPED into it: pr-approve wants a person.
cat > "$TMP/at-terminal.py" <<'PY'
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
os.write(fd, os.environ["TYPED"].encode() + b"\n")
try:
    while os.read(fd, 1024):
        pass
except OSError:  # how Linux reports that the program closed the terminal
    pass
sys.exit(1 if os.waitpid(pid, 0)[1] else 0)
PY
approve(){ # approve <merge outcome> <pr> [typed]  — each outcome gets its own learned log
  mkdir -p "$TMP/ap-$1-$2"
  HOME="$TMP/ap-$1-$2" MERGE="$1" TYPED="${3:-9}" PATH="$TMP/apshim:$PATH" \
    python3 "$TMP/at-terminal.py" "$BIN/pr-approve" "$2" >/dev/null 2>&1
}
learned(){ cut -f2 "$TMP/ap-$1-$2/.config/agent-standard/known-patterns.tsv" 2>/dev/null | sort | tr '\n' ' '; }
approve refused 9 && no "a refused merge reported success" || ok "a refused merge exits nonzero"
[ -z "$(learned refused 9)" ] && ok "a refused merge teaches nothing" \
                              || no "a refused merge taught: $(learned refused 9)"
approve ok 9 && [ "$(learned ok 9)" = "agent-instructions code-edit docs " ] \
  && ok "a merged PR teaches its own files" || no "a merged PR taught: '$(learned ok 9)'"
approve undeleted 9 && [ "$(learned undeleted 9)" = "agent-instructions code-edit docs " ] \
  && ok "a merge counts even when gh could not delete the branch" \
  || no "merged with the branch left behind: taught '$(learned undeleted 9)'"
approve ok no-such-pr && no "an unknown PR reported success" || ok "an unknown PR exits nonzero"
[ -z "$(learned ok no-such-pr)" ] && ok "an unknown PR teaches nothing from the current branch" \
                                  || no "an unknown PR taught: $(learned ok no-such-pr)"
# An agent's shell has no terminal. Piping the right number in must not count as a person.
mkdir -p "$TMP/ap-agent"
echo 9 | HOME="$TMP/ap-agent" MERGE=ok PATH="$TMP/apshim:$PATH" "$BIN/pr-approve" 9 >"$TMP/ap-agent/out" 2>&1 \
  && no "approved with no person there" || ok "with no person there, it refuses"
[ ! -e "$TMP/ap-agent/merge-tried" ] && [ ! -s "$TMP/ap-agent/.config/agent-standard/known-patterns.tsv" ] \
  && ok "and merges nothing, teaches nothing" || no "no person there, yet it merged or learned"
grep -q "your own terminal" "$TMP/ap-agent/out" && ok "and says where to run it" || no "refusal does not say what to do"
rm -rf "$TMP/ap-ok-9"
approve ok 9 8 && no "the wrong number was accepted" || ok "typing another number refuses"
[ ! -e "$TMP/ap-ok-9/merge-tried" ] && ok "and never asks GitHub to merge" || no "wrong number, yet it tried to merge"

# ── wt: parallel hand-out must not share a worktree ──────────────────────────
echo "wt:"
make_repo "$TMP/wtrepo"
w1="$("$BIN/wt" new)"
w2="$("$BIN/wt" new)"
[ -n "$w1" ] && [ -n "$w2" ] && [ "$w1" != "$w2" ] && ok "two wt-new calls hand out distinct worktrees" \
                                                   || no "worktrees collided: '$w1' vs '$w2'"
"$BIN/wt" free "$w1" >/dev/null
w3="$("$BIN/wt" new)"
[ "$w3" = "$w1" ] && ok "freed worktree is reused" || no "expected reuse of $w1, got $w3"
"$BIN/wt" clean >/dev/null 2>&1

# the same, at the same moment: with an idle tree to fight over, and with none
shared=0; failed=0
for start in idle none idle none idle none; do
  if [ "$start" = idle ]; then w="$("$BIN/wt" new)"; "$BIN/wt" free "$w" >/dev/null; fi
  : > "$TMP/wtout"
  for _ in 1 2 3 4; do "$BIN/wt" new >> "$TMP/wtout" 2>/dev/null & done; wait
  [ "$(sort -u "$TMP/wtout" | grep -c .)" = "$(grep -c . "$TMP/wtout")" ] || shared=$((shared+1))
  [ "$(grep -c . "$TMP/wtout")" = 4 ] || failed=$((failed+1))
  "$BIN/wt" clean >/dev/null 2>&1
done
[ "$shared" = 0 ] && ok "parallel wt-new calls never share a worktree" || no "a worktree was shared in $shared of 6 rounds"
[ "$failed" = 0 ] && ok "every parallel wt-new call gets a worktree" || no "a call came back empty in $failed of 6 rounds"

w1="$("$BIN/wt" new)"; w2="$("$BIN/wt" new)"; echo work > "$w1/unsaved"
"$BIN/wt" clean >/dev/null 2>&1
[ -f "$w1/unsaved" ] && [ ! -d "$w2" ] && ok "wt clean keeps a worktree with uncommitted work" \
                                       || no "wt clean lost work, or kept a clean worktree"
"$BIN/wt" clean --force >/dev/null 2>&1
[ ! -d "$w1" ] && ok "wt clean --force removes it" || no "wt clean --force left $w1"

# ── fake-green: a diff that reaches green by hiding a failure is reported ────
echo "fake-green:"
make_repo "$TMP/fg"
mkdir -p tests .github/workflows src
printf 'def test_one():\n    assert 1\n\ndef test_two():\n    assert 2\n' > tests/test_a.py
printf 'jobs:\n  t:\n    timeout-minutes: 10\n    steps:\n      - run: npm test\n' > .github/workflows/ci.yml
printf 'it("adds", () => {})\n' > src/a.test.js
git add -A && git commit -qm base
fg_case(){ # fg_case <want rc> <name> <file> <line to append>
  printf '%b\n' "$4" >> "$3"
  out="$("$BIN/fake-green" main 2>&1)"; rc=$?
  [ "$rc" = "$1" ] && ok "$2" || no "$2: exit $rc, wanted $1: $out"
  git reset -q --hard && git clean -qfd
}
fg_case 1 "a skipped test"             tests/test_a.py          '@pytest.mark.skip\ndef test_three(): pass'
fg_case 1 "a .only that drops the rest" src/a.test.js           'it.only("x", () => {})'
fg_case 1 "a retried test"             tests/test_a.py          '@pytest.mark.flaky(reruns=3)\ndef test_three(): pass'
fg_case 1 "a retry flag in CI"         .github/workflows/ci.yml '      - run: npx playwright test --retries=2'
fg_case 1 "a fixed wait in a test"     tests/test_a.py          '    time.sleep(5)'
fg_case 1 "an ignored CI step"         .github/workflows/ci.yml '        continue-on-error: true'
fg_case 1 "a swallowed exit code"      .github/workflows/ci.yml '      - run: npm run lint || true'
fg_case 1 "a skipped git hook"         src/deploy.sh            'git push --no-verify'
# the untouched repo, and honest changes that look a little like the above
fg_case 0 "a new test is fine"         tests/test_a.py          'def test_three():\n    assert 3'
fg_case 0 "a retry in product code is fine" src/client.py       'retries = 3\ntime.sleep(1)'
fg_case 0 "|| true on a non-check is fine"  src/deploy.sh       'rm old.log || true'
fg_case 0 "prose and comments are fine" README.md               'never write npm test || true'
fg_case 0 "a commented line is fine"   .github/workflows/ci.yml '      # continue-on-error: true'
fg_case 0 "a retry count of zero is fine" playwright.config.ts  'export default { retries: 0 }'

sed 's/timeout-minutes: 10/timeout-minutes: 60/' .github/workflows/ci.yml > x && mv x .github/workflows/ci.yml
"$BIN/fake-green" main | grep -q "ci.yml:3 .*10 to 60" && ok "a raised timeout, with its line" || no "a raised timeout was missed"
sed 's/timeout-minutes: 60/timeout-minutes: 5/' .github/workflows/ci.yml > x && mv x .github/workflows/ci.yml
"$BIN/fake-green" main >/dev/null && ok "a lowered timeout is fine" || no "a lowered timeout was flagged"
git reset -q --hard
sed '4,5d' tests/test_a.py > x && mv x tests/test_a.py
"$BIN/fake-green" main | grep -q "1 fewer" && ok "a test that disappeared" || no "a missing test was missed"
tail -n 2 <(git show HEAD:tests/test_a.py) > tests/test_b.py
"$BIN/fake-green" main >/dev/null && ok "a test moved to a new file is fine" || no "a moved test was flagged"
git reset -q --hard; git clean -qfd
git rm -q src/a.test.js; "$BIN/fake-green" main | grep -q "src/a.test.js.*deleted" && ok "a deleted test file" || no "a deleted test file was missed"
git reset -q --hard
"$BIN/fake-green" no-such-base >/dev/null 2>&1; [ $? = 2 ] && ok "an unreadable base is no answer, not a pass" || no "a bad base was accepted"
git switch -qc committed; echo '@pytest.mark.skip' >> tests/test_a.py; git commit -qam x
"$BIN/fake-green" main >/dev/null; [ $? = 1 ] && ok "committed changes are read too" || no "a committed skip was missed"
(cd tests && "$BIN/fake-green" main >/dev/null); [ $? = 1 ] && ok "works from a subfolder" || no "missed from a subfolder"

# ── land-safely: failing tests must gate (abort before push) ─────────────────
echo "land-safely:"
make_repo "$TMP/takenorigin"
cd "$TMP" && git clone -q "$TMP/takenorigin" taken && cd taken || exit 1
git branch land/my-change && echo new > new.txt
"$BIN/land-safely" "my change" >/dev/null 2>&1 && no "a taken branch name reported success" \
                                              || ok "a taken branch name stops the run"
[ "$(git rev-parse main)" = "$(git rev-parse origin/main)" ] && [ -f new.txt ] \
  && ok "and leaves main and your changes alone" || no "work was committed to main"
"$BIN/land-safely" "title" -m >/dev/null 2>&1 & pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
if kill "$pid" 2>/dev/null; then no "-m without a value hangs"
elif wait "$pid"; then no "-m without a value was accepted"
else ok "-m without a value is refused"; fi

# ── land-safely + agent-review: a second agent must pass it before it leaves ──
# Fake claude: records what it was asked and prints whatever $REVIEW says. Fake gh:
# records the calls, so a merge shows up as "pr merge".
mkdir -p "$TMP/revshim"
printf '#!/bin/sh\ncat > "%s/review-ask"\neval "${ON_REVIEW:-}" >/dev/null 2>&1\nprintf "%%b\\n" "$REVIEW"\n' "$TMP" > "$TMP/revshim/claude"
# $CI_SAYS (not $CI, which GitHub sets) is what GitHub answers about the checks: a list of states, one per question asked.
cat > "$TMP/revshim/gh" <<GH
#!/bin/sh
echo "\$*" >> "$TMP/gh-calls"
case "\$*" in *statusCheckRollup*)
  n=\$(grep -c statusCheckRollup "$TMP/gh-calls")
  set -- \${CI_SAYS:-none}; while [ "\$n" -gt 1 ] && [ \$# -gt 1 ]; do shift; n=\$((n-1)); done
  [ "\$1" = error ] && exit 1
  [ "\$1" = old ] && { echo "0000000 green"; exit 0; }
  echo "\$(git rev-parse HEAD) \$1" ;;
esac
GH
export LAND_CI_POLL=0   # no real waiting between questions
chmod +x "$TMP/revshim/claude" "$TMP/revshim/gh"
review_case(){ # review_case <name> <what the reviewer says> [land-safely flag]
  make_repo "$TMP/$1-origin"
  cd "$TMP" && git clone -q "$TMP/$1-origin" "$1" && cd "$1" || exit 1
  : > "$TMP/gh-calls"; echo "second line" >> README.md
  [ -z "${teach_extra:-}" ] || echo "$teach_extra" > check.sh
  # the same edit approved twice, so pr-risk alone would auto-merge it
  git switch -qc teach && git add -A && git commit -qm teach
  "$BIN/pr-risk" learn main >/dev/null; "$BIN/pr-risk" learn main >/dev/null
  git switch -q main && git merge -q --squash teach >/dev/null 2>&1 && git reset -q
  REVIEW="$2" PATH="$TMP/revshim:$PATH" "$BIN/land-safely" ${3:+"$3"} "change $1" > "$TMP/$1.out" 2>&1
}
pushed(){ git -C "$TMP/$1-origin" show-ref -q --heads "refs/heads/land/change-$1"; }

review_case blocked "README.md:2 is wrong\nVERDICT: BLOCK" && no "a blocked change exited 0" \
                                                          || ok "a blocked change stops the run"
pushed blocked && no "a blocked change reached the remote" || ok "and is never pushed"
grep -q "second line" "$TMP/review-ask" && grep -q "change blocked" "$TMP/review-ask" \
  && ok "the reviewer gets the goal and the diff" || no "the reviewer was not shown the change"

review_case passed "fine\n**VERDICT: PASS**"
pushed passed && grep -q "^pr merge" "$TMP/gh-calls" && ok "a passed routine change merges" \
                                                     || no "a passed change did not merge: $(tail -3 "$TMP/passed.out")"
for c in "silent::" "vague:Looks good, VERDICT: PASS I think:" "skipped:VERDICT: PASS:--no-review"; do
  n="${c%%:*}"; flag="${c##*:}"; said="${c#*:}"; said="${said%:*}"
  review_case "$n" "$said" ${flag:+"$flag"}
  pushed "$n" && ! grep -q "^pr merge" "$TMP/gh-calls" && grep -q "needs-human" "$TMP/gh-calls" \
    && ok "no verdict ($n) opens the PR and waits for a human" || no "$n: $(tail -3 "$TMP/$n.out")"
done

# the same routine, reviewed change, except that it also hides a failure
teach_extra='npm test || true'
review_case hidden "VERDICT: PASS"
pushed hidden && ! grep -q "^pr merge" "$TMP/gh-calls" && grep -q "needs-human" "$TMP/gh-calls" \
  && ok "a change that hides a failure waits for a human, even when reviewed" || no "hidden: $(tail -3 "$TMP/hidden.out")"
grep -q "npm test || true" "$TMP/gh-calls" && ok "and the PR says what was found" || no "the PR does not name the finding"
teach_extra=""

# the same routine, reviewed change, whose author says it cannot be taken back
undo_case(){ # undo_case <name> <end of the decision line>
  make_repo "$TMP/$1-origin"; cd "$TMP" && git clone -q "$TMP/$1-origin" "$1" && cd "$1" || exit 1
  : > "$TMP/gh-calls"; git switch -qc work; echo "second line" >> README.md
  git commit -qam "change it" -m "Decision: drop the old column, not keep both. $2"
  "$BIN/pr-risk" learn main >/dev/null; "$BIN/pr-risk" learn main >/dev/null
  REVIEW="VERDICT: PASS" PATH="$TMP/revshim:$PATH" "$BIN/land-safely" "change $1" > "$TMP/$1.out" 2>&1
}
undo_case easy "Easy to undo."
grep -q "^pr merge" "$TMP/gh-calls" && ok "a decision that is easy to undo merges" || no "easy: $(tail -3 "$TMP/easy.out")"
undo_case hard "Hard to
undo."
! grep -q "^pr merge" "$TMP/gh-calls" && grep -q "needs-human" "$TMP/gh-calls" \
  && ok "one that is hard to undo waits for a human, even when reviewed" || no "hard: $(tail -3 "$TMP/hard.out")"
grep -q "drop the old column" "$TMP/gh-calls" && ok "and the PR says which decision" || no "the PR does not name the decision"

# ── land-safely: main can move while the reviewer reads ──────────────────────
# Two changes can each pass alone and fail together. The fake reviewer lands another
# change on main; the fake npm runs the repo's own test.sh.
mkdir -p "$TMP/npmshim"
printf '#!/bin/sh\necho run >> "%s/npm-calls"\neval "${ON_TEST:-}" >/dev/null 2>&1\nexec sh ./test.sh\n' "$TMP" > "$TMP/npmshim/npm"
chmod +x "$TMP/npmshim/npm"
land_on_main(){ # land_on_main <name> <shell edit>  — another change reaches origin/main
  printf 'cd "%s-other" && git pull -q && %s && git add -A && git commit -qm other && git push -q origin HEAD:main' "$TMP/$1" "$2"
}
race_case(){ # race_case <name>  — README.md gains a line; the repo's test forbids a+b both "new"
  git init -q --bare "$TMP/$1-origin"
  make_repo "$TMP/$1-other"
  printf '{"name":"x","scripts":{"test":"x"}}\n' > package.json
  echo old > a; echo old > b
  echo '! { [ "$(cat a)" = new ] && [ "$(cat b)" = new ]; }' > test.sh
  eval "${base_extra:-}"
  git add -A && git commit -qm base && git remote add origin "$TMP/$1-origin" && git push -qu origin main
  cd "$TMP" && git clone -q "$TMP/$1-origin" "$1" && cd "$1" || exit 1
  : > "$TMP/gh-calls"; : > "$TMP/npm-calls"
  echo new > a
  git switch -qc teach && git commit -qam teach
  "$BIN/pr-risk" learn main >/dev/null; "$BIN/pr-risk" learn main >/dev/null
  git switch -q main && git merge -q --squash teach >/dev/null 2>&1 && git reset -q
  REVIEW="VERDICT: PASS" PATH="$TMP/npmshim:$TMP/revshim:$PATH" "$BIN/land-safely" "change $1" > "$TMP/$1.out" 2>&1
}
merged(){ grep -q "^pr merge" "$TMP/gh-calls"; }
held(){ ! merged && grep -q "needs-human" "$TMP/gh-calls"; }

ON_REVIEW=""; export ON_REVIEW
race_case still && merged && [ "$(grep -c . "$TMP/npm-calls")" = 1 ] \
  && ok "main did not move: tested once, merged" || no "still: $(tail -3 "$TMP/still.out")"

ON_REVIEW="$(land_on_main apart 'echo hi > unrelated')"
race_case apart
head="$(git -C "$TMP/apart-origin" rev-parse land/change-apart 2>/dev/null)"
[ "$(grep -c . "$TMP/npm-calls")" = 2 ] && git -C "$TMP/apart-origin" merge-base --is-ancestor main land/change-apart \
  && ok "main moved: the change is tested again on top of it" || no "apart: $(tail -3 "$TMP/apart.out")"
grep -q "^pr merge.*--match-head-commit $head" "$TMP/gh-calls" \
  && ok "and only the exact commit that was tested may merge" || no "merge not pinned: $(grep '^pr merge' "$TMP/gh-calls")"

ON_REVIEW="$(land_on_main clash 'echo new > b')"
race_case clash && no "a change that breaks the new main exited 0" || ok "passes alone, fails with what landed: the run fails"
held && ok "and it waits instead of merging" || no "clash: $(tail -3 "$TMP/clash.out")"

# the builder fixes it on the same branch, whose old commits are already on the remote
ON_REVIEW=""; echo old > b
REVIEW="VERDICT: PASS" PATH="$TMP/npmshim:$TMP/revshim:$PATH" "$BIN/land-safely" "change clash" > "$TMP/clash.out" 2>&1 \
  && [ "$(git -C "$TMP/clash-origin" rev-parse land/change-clash)" = "$(git rev-parse HEAD)" ] \
  && ok "a fixed change can be pushed again after the rebase" || no "re-run: $(tail -3 "$TMP/clash.out")"

ON_REVIEW="$(land_on_main conflict 'echo other > a')"
race_case conflict && no "a conflicting change exited 0" || ok "a conflict with what landed fails the run"
held && [ -z "$(git status --porcelain)" ] && [ ! -d .git/rebase-merge ] \
  && ok "and leaves no half-finished rebase" || no "conflict: $(git status | head -3)"

ON_REVIEW=""; ON_TEST="$(land_on_main busy 'date +%s%N >> unrelated; echo $$ >> unrelated')"; export ON_TEST
race_case busy; held && [ "$(grep -c . "$TMP/npm-calls")" -le 4 ] \
  && ok "a main that never stops moving ends in a hold, not a loop" || no "busy: $(tail -3 "$TMP/busy.out")"
ON_TEST=""

# in a worktree, gh merges and then fails to delete the branch: that is still a merge
cp "$TMP/revshim/gh" "$TMP/gh-plain"
printf 'case "$*" in "pr merge"*) exit 1 ;; "pr view"*state*) echo "${PR_STATE:-}" ;; esac\n' >> "$TMP/revshim/gh"
PR_STATE=MERGED; export PR_STATE
race_case worktree; grep -q "✓ merged" "$TMP/worktree.out" && ok "a merge counts even if gh could not delete the branch" || no "worktree: $(tail -3 "$TMP/worktree.out")"
PR_STATE=OPEN
race_case refusal; grep -q "✓ merged" "$TMP/refusal.out" && no "a failed merge was reported as merged" || ok "a merge GitHub refused is not reported as merged"
mv "$TMP/gh-plain" "$TMP/revshim/gh"

# CI on the pull request has to pass as well, and no answer is not a pass
ci_case(){ CI_SAYS="$2"; export CI_SAYS; race_case "$1"; }
ci_case cigreen "none pending old green" && merged && ok "waits for CI on the pushed commit, then merges" || no "cigreen: $(tail -3 "$TMP/cigreen.out")"
ci_case cired "pending failed" && no "red CI exited 0" || ok "red CI fails the run"
held && ok "and waits for a human" || no "cired: $(tail -3 "$TMP/cired.out")"
for c in "slow:pending" "silent2:error" "stuck:old"; do
  ci_case "${c%%:*}" "${c#*:}"; held && ok "CI that never answers (${c#*:}) is not a pass" || no "$c: $(tail -3 "$TMP/${c%%:*}.out")"
done
base_extra='mkdir -p .github/workflows; printf "on:\n  pull_request:\n" > .github/workflows/ci.yml'
ci_case nostart "none"; held && ok "a repo whose CI never started waits for a human" || no "nostart: $(tail -3 "$TMP/nostart.out")"
base_extra='mkdir -p .github/workflows; printf "on:\n  schedule:\n    - cron: x\njobs:\n  a:\n    if: github.event.pull_request.number\n" > .github/workflows/nightly.yml'
ci_case nopr "none"; merged && ok "a workflow that does not run on pull requests is not waited for" || no "nopr: $(tail -3 "$TMP/nopr.out")"
base_extra=""; CI_SAYS=""

# a push the remote refuses must stop the run, not go on to merge an older commit
ON_REVIEW="printf '#!/bin/sh\nexit 1\n' > '$TMP/refused-origin/hooks/pre-receive'; chmod +x '$TMP/refused-origin/hooks/pre-receive'"
race_case refused && no "a refused push exited 0" || ok "a refused push stops the run"
merged && no "and it still tried to merge" || ok "and nothing is merged"
ON_REVIEW=""

# a repo's own gate has many names, and a change nothing tested must not merge itself
gate_case(){ # gate_case <name> <gate file or npm script> <pass|fail>  — "none" adds no gate
  make_repo "$TMP/$1-origin"
  case "$2" in
    none) ;;
    npm:*) printf '{"name":"x","scripts":{"%s":"x"}}\n' "${2#npm:}" > package.json ;;
    *) mkdir -p "$(dirname "$2")"
       printf '#!/bin/sh\necho run >> "%s/gate-calls"\n[ "$(cat a)" != broken ]\n' "$TMP" > "$2"; chmod +x "$2" ;;
  esac
  echo '[ "$(cat a)" != broken ]' > test.sh; echo old > a
  git add -A && git commit -qm base
  cd "$TMP" && git clone -q "$TMP/$1-origin" "$1" && cd "$1" || exit 1
  : > "$TMP/gh-calls"; : > "$TMP/npm-calls"; : > "$TMP/gate-calls"
  if [ "$3" = pass ]; then echo new > a; else echo broken > a; fi
  git switch -qc teach && git commit -qam teach
  "$BIN/pr-risk" learn main >/dev/null; "$BIN/pr-risk" learn main >/dev/null
  git switch -q main && git merge -q --squash teach >/dev/null 2>&1 && git reset -q
  REVIEW="VERDICT: PASS" PATH="$TMP/npmshim:$TMP/revshim:$PATH" "$BIN/land-safely" "change $1" > "$TMP/$1.out" 2>&1
}
for g in npm:verify check.sh tools/verify.sh scripts/verify.sh tests/run-tests.sh; do
  n="gate-$(echo "$g" | tr -c 'a-z\n' -)"
  gate_case "$n-bad" "$g" fail && no "$g failed and land-safely went on" || ok "a failing $g stops the run"
  pushed "$n-bad" && no "and it was pushed" || ok "and nothing is pushed"
  gate_case "$n-good" "$g" pass && merged && grep -q run "$TMP/npm-calls" "$TMP/gate-calls" \
    && ok "a passing $g merges" || no "$g: $(tail -3 "$TMP/$n-good.out")"
done
gate_case untested none pass; held && grep -q "NOTHING TESTED IT" "$TMP/untested.out" \
  && ok "code in a repo with no checks waits for a human" || no "untested: $(tail -3 "$TMP/untested.out")"

if command -v npm >/dev/null 2>&1; then
  make_repo "$TMP/gaterepo-origin"
  cd "$TMP" && git clone -q "$TMP/gaterepo-origin" gaterepo && cd gaterepo || exit 1
  printf '{"name":"x","version":"0.0.0","scripts":{"test":"exit 1"}}\n' > package.json
  if "$BIN/land-safely" "failing change" >/dev/null 2>&1; then
    no "land-safely pushed despite failing tests"
  else
    ok "land-safely aborts when npm test fails"
  fi
  git -C "$TMP/gaterepo-origin" show-ref -q --heads "refs/heads/land/failing-change" \
    && no "failing branch reached the remote" \
    || ok "nothing was pushed to the remote"
  # a typecheck failure gates too: compile errors live in files no test loads
  make_repo "$TMP/tcrepo-origin"
  cd "$TMP" && git clone -q "$TMP/tcrepo-origin" tcrepo && cd tcrepo || exit 1
  printf '{"name":"x","version":"0.0.0","scripts":{"test":"exit 0","typecheck":"exit 1"}}\n' > package.json
  if "$BIN/land-safely" "type error" >/dev/null 2>&1; then
    no "land-safely pushed despite a failing typecheck"
  else
    ok "land-safely aborts when npm run typecheck fails"
  fi
else
  echo "  - skipped (npm not installed)"
fi

# ── adopt: the friendly onboarding wizard ────────────────────────────────────
echo "adopt:"
mkdir -p "$TMP/adoptrepo" && cd "$TMP/adoptrepo" || exit 1
printf 'My project notes\n' > CLAUDE.md
"$BIN/adopt" --check >/dev/null 2>&1 && no "adopt --check should fail before adoption" \
                                     || ok "adopt --check fails on an unadopted project"
"$BIN/adopt" --yes >/dev/null 2>&1
grep -q "My project notes" AGENTS.md 2>/dev/null && ok "existing CLAUDE.md content migrated into AGENTS.md" \
                                                 || no "CLAUDE.md content missing from AGENTS.md"
[ "$(head -1 CLAUDE.md)" = "@AGENTS.md" ] && ok "CLAUDE.md is the one-line include" \
                                          || no "CLAUDE.md is not the include: $(head -1 CLAUDE.md)"
[ -d docs/solutions ] && ok "fix-log directory created" || no "docs/solutions missing"
"$BIN/adopt" --check >/dev/null 2>&1 && ok "adopt --check passes after adoption" \
                                     || no "adopt --check still failing after adoption"
"$BIN/adopt" --yes >/dev/null 2>&1   # second run must change nothing
[ "$(grep -c '^## Keep in sync' AGENTS.md)" = "1" ] && ok "second run is idempotent (no duplicate sections)" \
                                                    || no "duplicate Keep-in-sync sections after re-run"
mkdir -p "$TMP/freshrepo" && cd "$TMP/freshrepo" || exit 1
"$BIN/adopt" --yes >/dev/null 2>&1
[ -f AGENTS.md ] && grep -q "^# freshrepo" AGENTS.md && ok "starter AGENTS.md created when none exists" \
                                                     || no "starter AGENTS.md missing or unnamed"

# ── adopt: maturity level gates on shape, not point count ────────────────────
echo "adopt maturity level:"
# A repo passing every check EXCEPT secret hygiene must NOT reach the top level —
# the missing .env floor caps it at L2 even at 5/6.
mkdir -p "$TMP/nosec" && cd "$TMP/nosec" && git init -q >/dev/null 2>&1
printf '# x\n## Keep in sync\n- a\n' > AGENTS.md
printf '@AGENTS.md\n' > CLAUDE.md
mkdir -p docs/solutions
lvl="$("$BIN/adopt" --check --json 2>/dev/null | sed 's/.*"level":\([0-9]*\).*/\1/')"
[ "$lvl" = "2" ] && ok "5/6 with no secret hygiene caps at L2 (not the top level)" \
                 || no "expected L2 without .gitignore .env, got L$lvl"
"$BIN/adopt" --check >/dev/null 2>&1 && no "--check should fail below the top level" \
                                     || ok "--check exits nonzero below the top level"
printf '.env\n' > .gitignore
lvl="$("$BIN/adopt" --check --json 2>/dev/null | sed 's/.*"level":\([0-9]*\).*/\1/')"
[ "$lvl" = "3" ] && ok "adding secret hygiene reaches L3" || no "expected L3 after .gitignore, got L$lvl"
for rule in .env.example .envrc '.env.*'; do
  printf '%s\n' "$rule" > .gitignore
  "$BIN/adopt" --check --json | grep -q '"id":"STD-05","key":"gitignore_env","pass":false' \
    && ok "ignoring only $rule does not count as ignoring .env" || no "$rule passed the .env check"
done
for rule in /.env '.env*' '**/.env'; do
  printf '%s\n' "$rule" > .gitignore
  "$BIN/adopt" --check --json | grep -q '"id":"STD-05","key":"gitignore_env","pass":true' \
    && ok "$rule counts as ignoring .env" || no "$rule failed the .env check"
done
printf '.env\n' > .gitignore
# The JSON contract exposes stable check IDs.
"$BIN/adopt" --check --json 2>/dev/null | grep -q '"id":"STD-05"' \
  && ok "--json exposes stable check IDs (STD-05)" || no "STD-05 id missing from --json"

# The checkup prints the whole L0-L3 ladder with the current rung bracketed, so a
# reader sees where a level sits without opening the spec. Here the repo is L3
# (secret hygiene was just added above), so L3 must be the bracketed rung and no
# other. Strip color codes before matching.
ladder="$("$BIN/adopt" --check 2>/dev/null | sed $'s/\033\\[[0-9;]*m//g' | grep 'ladder:')"
echo "$ladder" | grep -q 'L0 unharnessed' && echo "$ladder" | grep -q 'L3 safe' \
  && ok "checkup prints the full L0-L3 ladder" || no "ladder line missing a rung: '$ladder'"
echo "$ladder" | grep -q '\[L3 safe\]' \
  && ok "ladder brackets the current rung (L3)" || no "L3 not bracketed as current: '$ladder'"
echo "$ladder" | grep -qE '\[L[012] ' \
  && no "a non-current rung is bracketed: '$ladder'" || ok "only the current rung is bracketed"

# Advisory (non-scoring): the checkup warns about unpushed / unbacked work (§6) but
# NEVER lets it move the score. Build a repo with commits and no remote.
mkdir -p "$TMP/nopush" && cd "$TMP/nopush" && git init -q
printf '# x\n## Keep in sync\n- a\n' > AGENTS.md
printf '@AGENTS.md\n' > CLAUDE.md
printf '.env\n' > .gitignore
mkdir -p docs/solutions
git add -A && git -c user.email=t@t.t -c user.name=t commit -qm init
before_lvl="$("$BIN/adopt" --check --json 2>/dev/null | sed 's/.*"level":\([0-9]*\).*/\1/')"
"$BIN/adopt" --check 2>/dev/null | grep -q 'no git remote' \
  && ok "checkup warns about a repo with no remote" || no "no unbacked-work note on a remoteless repo"
# Advisory: a compiled stack whose ship gate never compiles gets a note (§1 static layer)
printf '{}\n' > tsconfig.json
printf '## Before shipping\n1. npm test\n' >> AGENTS.md
"$BIN/adopt" --check 2>/dev/null | grep -q 'no compile' \
  && ok "checkup notes a TS repo whose ship gate never compiles" || no "no compile-step note for tsconfig repo"
printf '2. npx tsc --noEmit\n' >> AGENTS.md
"$BIN/adopt" --check 2>/dev/null | grep -q 'no compile' \
  && no "compile-step note fired though the gate runs tsc" || ok "no compile-step note once the gate runs tsc"
rm tsconfig.json
# adding a remote (still nothing pushed) → the note changes but the level does not
git remote add origin "$TMP/nopush.git"
after_lvl="$("$BIN/adopt" --check --json 2>/dev/null | sed 's/.*"level":\([0-9]*\).*/\1/')"
[ "$before_lvl" = "$after_lvl" ] \
  && ok "push-state advisory does not change the score" || no "push state moved the level $before_lvl→$after_lvl"

# ── adopt: AGENTS.md growth is said out loud, never scored ───────────────────
echo "adopt (instruction size):"
make_repo "$TMP/growrepo"; cd "$TMP/growrepo" || exit 1
fill(){ head -c "$1" /dev/zero | tr '\0' 'x' > AGENTS.md; }   # an AGENTS.md of exactly $1 characters
size_note(){ "$BIN/adopt" --check 2>/dev/null | grep -E 'note: AGENTS.md (grew|is)'; }
days_ago(){ date -v-"$1"d +%Y-%m-%dT12:00:00 2>/dev/null || date -d "$1 days ago" +%Y-%m-%dT12:00:00; }
fill 8000; git add -A
GIT_AUTHOR_DATE="$(days_ago 120)" GIT_COMMITTER_DATE="$(days_ago 120)" git commit -qm "old guide"
fill 9500;  [ -z "$(size_note)" ] && ok "a little growth says nothing" || no "noted small growth: $(size_note)"
fill 12000; size_note | grep -q 'grew from 8000 to 12000' && ok "growing by half in 90 days is noted" \
                                                          || no "growth not noted: '$(size_note)'"
json="$("$BIN/adopt" --check --json 2>/dev/null)"
fill 8000; [ "$json" = "$("$BIN/adopt" --check --json 2>/dev/null)" ] && ok "and never changes the score" || no "growth changed the score"
fill 32768; size_note | grep -q 'Codex' && no "noted a file Codex reads whole" || ok "32 KiB exactly still fits"
fill 32769; size_note | grep -q 'Codex' && ok "past 32 KiB: says Codex cuts it off" || no "over the Codex limit, not noted"
make_repo "$TMP/shortguide"; cd "$TMP/shortguide" || exit 1
fill 3000; git add -A
GIT_AUTHOR_DATE="$(days_ago 120)" GIT_COMMITTER_DATE="$(days_ago 120)" git commit -qm "old guide"
fill 5000; [ -z "$(size_note)" ] && ok "a short guide may grow fast" || no "nagged about a short guide: $(size_note)"
fill 9000; [ -n "$(size_note)" ] && ok "until it is no longer short" || no "3000 to 9000 not noted"
make_repo "$TMP/newguide"; cd "$TMP/newguide" || exit 1
fill 3000; git add -A; git commit -qm "first guide"; fill 12000
[ -z "$(size_note)" ] && ok "a guide first written this quarter is not growth" || no "a new guide was called growth: $(size_note)"

# ── crew: CREW_MAX_PARALLEL caps a batch, remainder stays queued ─────────────
echo "crew:"
mkdir -p "$TMP/shim"
printf '#!/bin/sh\nexit 0\n' > "$TMP/shim/claude"
printf '#!/bin/sh\nexit 0\n' > "$TMP/shim/tmux"
chmod +x "$TMP/shim/claude" "$TMP/shim/tmux"
make_repo "$TMP/crewrepo"
PATH="$TMP/shim:$PATH" "$BIN/crew" add "$TMP/crewrepo" "task one"   >/dev/null
PATH="$TMP/shim:$PATH" "$BIN/crew" add "$TMP/crewrepo" "task two"   >/dev/null
PATH="$TMP/shim:$PATH" "$BIN/crew" add "$TMP/crewrepo" "task three" >/dev/null
PATH="$TMP/shim:$PATH" CREW_MAX_PARALLEL=1 "$BIN/crew" run >/dev/null 2>&1
queued="$(grep -c . "$HOME/.config/agent-standard/crew/queue.tsv")"
[ "$queued" = "2" ] && ok "cap of 1 launches one task, two stay queued" \
                    || no "expected 2 queued after capped run, got $queued"
PATH="$TMP/shim:$PATH" CREW_MAX_PARALLEL=0 "$BIN/crew" run >/dev/null 2>&1
queued="$(grep -c . "$HOME/.config/agent-standard/crew/queue.tsv")"
[ "$queued" = "0" ] && ok "cap of 0 (unlimited) drains the queue" \
                    || no "expected empty queue after unlimited run, got $queued"

# A repo with no commits cannot give a worktree. The agent must not start at all:
# with an empty path it used to start in crew's own cwd instead.
mkdir -p "$TMP/agentshim"
printf '#!/bin/sh\npwd >> "%s/agent-ran"\n' "$TMP" > "$TMP/agentshim/claude"
cat > "$TMP/agentshim/tmux" <<'TM'
#!/bin/sh
# run what a new window would run, in the caller's cwd
[ "$1" = new-window ] || exit 0
for last; do :; done
sh -c "$last" </dev/null >/dev/null 2>&1
TM
chmod +x "$TMP/agentshim/claude" "$TMP/agentshim/tmux"
git init -q "$TMP/emptyrepo"
PATH="$TMP/agentshim:$PATH" "$BIN/crew" add "$TMP/emptyrepo" "task" >/dev/null
printf '%s' "" > "$TMP/agent-ran"
out="$(cd "$TMP" && PATH="$TMP/agentshim:$PATH" SHELL=true "$BIN/crew" run 2>&1)"
if echo "$out" | grep -q "skipped \[emptyrepo\]" && [ ! -s "$TMP/agent-ran" ]; then
  ok "no worktree → task skipped, agent never starts"
else
  no "agent started without a worktree (in: $(cat "$TMP/agent-ran"))"
fi

# a queued objective is one line in the queue but must reach the agent whole
obj="$(printf 'fix the parser\n\tkeep C:\\new as is\nthen the docs')"
PATH="$TMP/shim:$PATH" "$BIN/crew" clear >/dev/null
rm -f "$HOME"/.config/agent-standard/crew/*.prompt
PATH="$TMP/shim:$PATH" "$BIN/crew" add "$TMP/crewrepo" "$obj" >/dev/null
[ "$(grep -c . "$HOME/.config/agent-standard/crew/queue.tsv")" = 1 ] \
  && ok "a multi-line objective is one task" || no "a multi-line objective was split"
PATH="$TMP/shim:$PATH" "$BIN/crew" run >/dev/null 2>&1
prompt="$(cat "$HOME"/.config/agent-standard/crew/*.prompt 2>/dev/null)"
case "$prompt" in *"pr-approve"*"a person's job"*) ok "crew agents are told approving is a person's job" ;;
  *) no "crew prompt does not say who approves" ;; esac
case "$prompt" in *"processes you started"*) ok "crew agents are told to stop only what they started" ;;
  *) no "crew prompt does not limit what agents stop" ;; esac
case "$prompt" in "$obj"*) ok "the agent gets every line of it" ;; *) no "the agent got: $(echo "$prompt" | head -3)" ;; esac
echo "$prompt" | grep -q 'land-safely -m "fix the parser" "fix the parser"' \
  && ok "its first line becomes the commit subject" || no "wrong commit subject in the prompt"

# ── install.sh: one-liner installer ──────────────────────────────────────────
echo "install.sh:"
ROOT="$(cd "$BIN/.." && pwd)"
idir="$TMP/installhome"; mkdir -p "$idir"
HOME="$idir" SHELL=/bin/zsh AGENT_STD_REPO="$ROOT" AGENT_STD_HOME="$idir/.agent-standard" \
  bash "$ROOT/install.sh" >/dev/null 2>&1
[ -x "$idir/.agent-standard/bin/adopt" ] && ok "installer clones and adopt is executable" \
                                         || no "adopt missing/not executable after install"
HOME="$idir" SHELL=/bin/zsh AGENT_STD_REPO="$ROOT" AGENT_STD_HOME="$idir/.agent-standard" \
  bash "$ROOT/install.sh" >/dev/null 2>&1
[ "$(grep -c 'agent-standard' "$idir/.zshrc")" = "1" ] && ok "re-run doesn't duplicate the PATH line" \
                                                       || no "PATH line duplicated on re-run"

# ── plugin surface: valid JSON, versions in lockstep, commands wired ─────────
if command -v jq >/dev/null 2>&1; then
  echo "plugin:"
  jq -e .name "$ROOT/.claude-plugin/plugin.json" >/dev/null 2>&1 \
    && jq -e '.plugins[0].name' "$ROOT/.claude-plugin/marketplace.json" >/dev/null 2>&1 \
    && ok "plugin.json and marketplace.json are valid JSON with names" \
    || no "plugin metadata invalid"
  # VERSION is the single source; sync-version --check gates the derived files
  # (plugin.json, marketplace.json, README pin) against it.
  if "$ROOT/bin/sync-version" --check >/dev/null 2>&1; then
    ok "plugin.json, marketplace.json, and README pin VERSION ($(tr -d '[:space:]' < "$ROOT/VERSION"))"
  else
    no "version drift — run bin/sync-version: $("$ROOT/bin/sync-version" --check 2>&1 | tail -1)"
  fi
fi

echo "commands:"
missing=""
for f in "$ROOT"/commands/*.md; do
  # every ${CLAUDE_PLUGIN_ROOT}/bin/<script> a command references must exist
  for s in $(grep -o 'CLAUDE_PLUGIN_ROOT}/bin/[a-z-]*' "$f" | sed 's|.*/bin/||' | sort -u); do
    [ -x "$ROOT/bin/$s" ] || missing="$missing $(basename "$f")->bin/$s"
  done
done
[ -z "$missing" ] && ok "command files reference existing bin/ scripts" \
                  || no "commands reference missing scripts:$missing"

# ── secrets-audit: a leak must fail the command, not just print ──────────────
# Fake gitleaks: reads the target's real git history and, like the real CLI, names
# the file only with --verbose and exits 0 after an ERR line when git itself fails.
echo "secrets-audit:"
mkdir -p "$TMP/leakshim" "$TMP/leakroot/m-notes" "$TMP/cleanroot/notes" "$TMP/leakhome/Code"
cat > "$TMP/leakshim/gitleaks" <<'GL'
#!/bin/sh
for repo; do :; done   # the last argument is the repo, as in the real CLI
log="$(git -C "$repo" log -p --all 2>/dev/null)" || echo '6:12PM ERR error="stderr is not empty"'
case "$log" in *FAKE_SECRET*) ;; *) echo "6:12PM INF no leaks found"; exit 0 ;; esac
case "$*" in *--verbose*) echo "File:        sub/key" ;; esac
echo "6:12PM WRN leaks found: 1"; exit 1
GL
chmod +x "$TMP/leakshim/gitleaks"
leaky_repo(){ make_repo "$1"; mkdir sub; echo FAKE_SECRET > sub/key; git add -A; git commit -qm key; git rm -q sub/key; git commit -qm "remove key"; mkdir -p sub; }
audit(){ PATH="$TMP/leakshim:$PATH" "$BIN/secrets-audit" "$@" >/dev/null 2>&1; echo $?; }
leaky_repo "$TMP/leakroot/a-leaky"; git worktree add -q "$TMP/leakwt" -b leakwt
make_repo "$TMP/leakroot/z-clean"; make_repo "$TMP/cleanroot/fine"; leaky_repo "$TMP/leakhome/Code/app"
got="$(audit "$TMP/leakroot/a-leaky")"
[ "$got" = 1 ] && ok "a secret in the history exits 1" || no "a leaky repo exited $got"
got="$(audit "$TMP/cleanroot/fine")"
[ "$got" = 0 ] && ok "a clean repo exits 0" || no "a clean repo exited $got"
PATH="$TMP/leakshim:$PATH" "$BIN/secrets-audit" "$TMP/leakroot/a-leaky" | grep -q 'sub/key' \
  && ok "a leak names the file it is in" || no "a leak was reported without its file"
cp -R "$TMP/cleanroot/fine" "$TMP/damaged"
tree="$(git -C "$TMP/damaged" rev-parse 'HEAD^{tree}')"
rm -f "$TMP/damaged/.git/objects/${tree:0:2}/${tree:2}"
got="$(audit "$TMP/damaged")"
[ "$got" = 1 ] && ok "history that git cannot read fails, not clean" || no "an unreadable repo exited $got"
got="$(audit "$TMP/leakwt")"
[ "$got" = 1 ] && ok "a linked worktree is scanned" || no "a leaky worktree exited $got"
got="$(audit "$TMP/leakroot/a-leaky/sub")"
[ "$got" = 1 ] && ok "a subfolder scans its repo" || no "a subfolder of a leaky repo exited $got"
got="$(audit "$TMP/leakroot/m-notes")"
[ "$got" = 2 ] && ok "a folder that is not a repo exits 2, not clean" || no "a non-repo exited $got"
got="$(AGENT_STD_ROOTS="$TMP/leakroot" audit --all)"
[ "$got" = 1 ] && ok "--all fails when only an earlier repo leaks" || no "--all over a leaky repo exited $got"
got="$(AGENT_STD_ROOTS="$TMP/cleanroot" audit --all)"
[ "$got" = 0 ] && ok "--all skips plain folders without failing" || no "--all over clean repos exited $got"
got="$(HOME="$TMP/leakhome" audit --all)"
[ "$got" = 1 ] && ok "--all covers ~/Code by default, as documented" || no "--all skipped ~/Code (exit $got)"
got="$(AGENT_STD_ROOTS="$TMP/no-such-root" audit --all)"
[ "$got" = 2 ] && ok "--all that finds no repos exits 2, not clean" || no "--all over nothing exited $got"

# a PATH with everything the script could need except gitleaks
mkdir -p "$TMP/noleaks"; for t in bash env git grep sed head; do ln -sf "$(command -v "$t")" "$TMP/noleaks/$t"; done
PATH="$TMP/noleaks" "$BIN/secrets-audit" "$BIN/.." >/dev/null 2>&1; got=$?
[ "$got" = 2 ] && ok "without gitleaks it exits 2, not clean" || no "without gitleaks it exited $got"

# ── repo-audit: twin-dir drift check ─────────────────────────────────────────
echo "repo-audit:"
mkdir -p "$TMP/twina" "$TMP/twinb" "$TMP/emptyroot"
printf 'same\n' > "$TMP/twina/shared";  printf 'same\n'  > "$TMP/twinb/shared"
printf 'one\n'  > "$TMP/twina/drifted"; printf 'two\n'   > "$TMP/twinb/drifted"
printf 'solo\n' > "$TMP/twina/only-in-a"
out="$(AGENT_STD_ROOTS="$TMP/emptyroot" AGENT_STD_TWIN_DIRS="$TMP/twina:$TMP/twinb" "$BIN/repo-audit")"
echo "$out" | grep -q '\*\*drifted\*\* differs' && ok "twin check flags the differing file" \
                                                || no "drifted file not flagged"
echo "$out" | grep -q '\*\*shared\*\*'  && no "identical file wrongly flagged" \
                                        || ok "identical file not flagged"
echo "$out" | grep -q '\*\*only-in-a\*\*' && no "unpaired file wrongly flagged" \
                                          || ok "file present in only one dir is ignored"
out="$(AGENT_STD_ROOTS="$TMP/emptyroot" "$BIN/repo-audit")"
echo "$out" | grep -q 'not configured' && ok "twin check is opt-in (skips when unset)" \
                                       || no "unset AGENT_STD_TWIN_DIRS should skip the check"

# every finding in the report counts, or the weekly number reads as all clear
make_repo "$TMP/countroot/x/dup"; make_repo "$TMP/countroot/y/dup"; touch "$TMP/countroot/old.zip"
out="$(AGENT_STD_ROOTS="$TMP/countroot" "$BIN/repo-audit")"
# 2 repos without AGENTS.md + 2 with no remote + 1 duplicate name + 1 zip
echo "$out" | grep -q 'Issues flagged: 6\.' && ok "duplicates and zips are counted" \
  || no "expected 6 issues, got: $(echo "$out" | grep 'Issues flagged')"

# work with no copy anywhere else is the risk this section exists to report
make_repo "$TMP/auditroot/one-disk"
make_repo "$TMP/auditorigin"
for r in pushed no-upstream; do git clone -q "$TMP/auditorigin" "$TMP/auditroot/$r"; done
cd "$TMP/auditroot/no-upstream" && git switch -qc idea && git commit -q --allow-empty -m idea
out="$(AGENT_STD_ROOTS="$TMP/auditroot" "$BIN/repo-audit" | sed -n '/^## .*unpushed work/,/^## Tracked/p')"
echo "$out" | grep -q 'one-disk.*unpushed: 1.*no remote' && ok "a repo with no remote is reported" \
                                                         || no "a repo with no remote was missed: $out"
echo "$out" | grep -q 'no-upstream.*unpushed: 1' && ok "a branch with no upstream is reported" \
                                                 || no "a branch with no upstream was missed: $out"
echo "$out" | grep -q '/pushed ' && no "a fully pushed repo wrongly reported" \
                                 || ok "a fully pushed repo is not reported"

# ── STANDARD.md ↔ docs/standard/ file links resolve ─────────────────────────
broken=""
for f in "$ROOT/STANDARD.md" "$ROOT"/docs/standard/*.md "$ROOT"/examples/*.md; do
  while IFS= read -r link; do
    [ -e "$(dirname "$f")/$link" ] || broken="$broken ${f##*/}:$link"
  done < <(grep -oE '\]\([^)#: ]+\.md' "$f" | sed 's/^](//' | sort -u)
done
[ -z "$broken" ] && ok "every file link in the spec and its section files resolves" \
  || no "every file link in the spec and its section files resolves (broken:$broken)"

# ── README → STANDARD.md anchor links resolve ────────────────────────────────
echo "readme anchors:"
grep '^##' "$ROOT/STANDARD.md" | sed -e 's/^#\{1,\} //' -e 's/`//g' \
  | awk '{s=tolower($0); gsub(/[^a-z0-9 -]/,"",s); gsub(/ /,"-",s); print s}' > "$TMP/anchors"
broken=""
while IFS= read -r a; do
  grep -qx "$a" "$TMP/anchors" || broken="$broken $a"
done < <(grep -o 'STANDARD\.md#[a-z0-9-]*' "$ROOT/README.md" | sed 's/.*#//' | sort -u)
[ -z "$broken" ] && ok "every README link into STANDARD.md matches a real heading" \
                 || no "broken README anchors:$broken"

# ── README tree lists every script (a "Keep in sync" rule, now checked) ──────
listed="$(sed -n '/^bin\/  /,/^tests\//p' "$ROOT/README.md" | grep -oE '[a-z][a-z-]*')"
missing=""
for f in "$BIN"/*; do
  echo "$listed" | grep -qx "$(basename "$f")" || missing="$missing $(basename "$f")"
done
[ -z "$missing" ] && ok "the README lists every bin/ script" || no "missing from the README tree:$missing"

# ── this repo's own "Keep in sync" rules, each proved by breaking it ─────────
echo "own rules:"
fm_keys(){ awk '/^---$/ { n++; next } n==1 && /^[a-z_]+:/ { sub(/:.*/, ""); print }' | sort | tr '\n' ' '; }
own_rules(){ ( cd "$1" || { echo "cannot read $1"; exit; }   # prints one line per broken rule
  # every remote action is pinned to a commit, with the version in a comment
  grep -hE '^[ -]*uses: ' .github/workflows/*.yml action.yml | grep -vE 'uses: (\./|[^@ ]+@[0-9a-f]{40} # v[0-9])' | sed 's/^/unpinned action: /'
  # every manifest that carries a version is one sync-version writes
  for f in .*-plugin/*.json; do
    ! grep -q '"version"' "$f" || grep -qxF "$f" bin/sync-version || echo "sync-version does not know $f"
  done
  for f in bin/*; do grep -q "\`${f##*/}\|bin/${f##*/}" CHANGELOG.md || echo "not in the CHANGELOG: $f"; done
  # the skeleton in STANDARD.md, minus the section that is optional everywhere
  sed -n '/^### AGENTS.md skeleton/,/^### /p' STANDARD.md | grep '^## ' | grep -v '^## Diagrams' | while IFS= read -r h; do
    for f in examples/AGENTS.md AGENTS.md; do grep -qxF "$h" "$f" || echo "$f lacks the skeleton's $h"; done
  done
  want="$(sed -n '/^## 2\. /,/^## 3\. /p' STANDARD.md | fm_keys)"
  for f in templates/docs/solutions/*.md docs/solutions/*.md; do
    [ "$(fm_keys < "$f")" = "$want" ] || echo "$f does not have the fields §2 asks for ($want)"
  done
) }
broken="$(own_rules "$ROOT")"
[ -z "$broken" ] && ok "every rule holds" || no "$broken"
planted(){ # planted <what should be reported> <shell edit that breaks the rule>
  rm -rf "$TMP/own" && mkdir "$TMP/own"
  ( cd "$ROOT" && cp -R .github .claude-plugin .codex-plugin .cursor-plugin action.yml bin docs examples templates \
      AGENTS.md CHANGELOG.md STANDARD.md "$TMP/own" )
  ( cd "$TMP/own" && eval "$2" )
  out="$(own_rules "$TMP/own")"
  case "$out" in *"$1"*) ok "caught when planted: $1" ;; *) no "missed: $1 (got: $out)" ;; esac
}
planted "unpinned action" "echo '      - uses: actions/checkout@v4' >> .github/workflows/ci.yml"
planted "sync-version does not know .new-plugin" "mkdir .new-plugin; echo '{\"version\": \"1.0.0\"}' > .new-plugin/plugin.json"
planted "not in the CHANGELOG: bin/brand-new" "touch bin/brand-new"
planted "examples/AGENTS.md lacks the skeleton's ## Gotchas" "sed 's/^## Gotchas/## Traps/' examples/AGENTS.md > x && mv x examples/AGENTS.md"
planted "does not have the fields §2 asks for" "awk '{print} /^problem_type: bug/ {print \"severity: high | low\"}' STANDARD.md > x && mv x STANDARD.md"

# ── check-config.sh: locks down a loose .env ─────────────────────────────────
echo "check-config.sh:"
cd "$TMP" && mkdir -p cfg && cd cfg || exit 1
touch .env.local && chmod 644 .env.local
bash "$BIN/../templates/hooks/scripts/check-config.sh" >/dev/null
perms="$(stat -c '%a' .env.local 2>/dev/null || stat -f '%Lp' .env.local)"
[ "$perms" = "600" ] && ok ".env.local auto-chmodded to 600" || no ".env.local is $perms, expected 600"

# ── review-gate.sh: blocks commit until a marker exists ──────────────────────
echo "review-gate.sh:"
GATE="$BIN/../templates/hooks/scripts/review-gate.sh"
make_repo "$TMP/gaterepo" >/dev/null
export TMPDIR="$TMP/gatetmp"
# As in Claude Code: the hook learns the session from its payload, and the review
# step from the environment of the shell it runs in.
commit_in(){ printf '{"session_id":"%s","tool_input":{"command":"git commit -m x"}}' "$1" | PATH="${2:-$PATH}" bash "$GATE" 2>&1; }
out="$(commit_in s1)"
[ "$?" -eq 2 ] && ok "commit blocked when no review marker" || no "expected exit 2 with no marker"
echo "$out" | grep -q 'REVIEW_GATE_OFF=1 git commit' \
  && no "it advertises a bypass that the hook never sees" || ok "it does not advertise a bypass that cannot work"
printf '{"session_id":"s1","tool_input":{"command":"ls"}}' | bash "$GATE" >/dev/null 2>&1
[ "$?" -eq 0 ] && ok "non-commit command passes through" || no "non-commit should exit 0"
CLAUDE_CODE_SESSION_ID=s1 bash "$GATE" --pass code-reviewed >/dev/null 2>&1
commit_in s1 >/dev/null
[ "$?" -eq 0 ] && ok "commit allowed after marker written" || no "expected exit 0 after marker"
commit_in s2 >/dev/null
[ "$?" -eq 2 ] && ok "a review in one session does not unlock another" || no "session s2 was unlocked by s1's review"
unset TMPDIR

# ── guard-large-read.sh: long text is blocked, an image is not ───────────────
echo "guard-large-read.sh:"
if command -v jq >/dev/null 2>&1; then
  READGUARD="$BIN/../templates/hooks/scripts/guard-large-read.sh"
  awk 'BEGIN{for(i=0;i<400;i++)print "x"}' > "$TMP/long.txt"
  { printf '\211PNG\r\n\032\n\000\000\000\rIHDR'; cat "$TMP/long.txt"; } > "$TMP/pic.png"
  reads(){ printf '{"tool_name":"Read","tool_input":{"file_path":"%s"}}' "$1" | bash "$READGUARD"; }
  reads "$TMP/long.txt" | grep -q '"block"' && ok "a long text file is blocked" || no "a long text file got through"
  reads "$TMP/pic.png" | grep -q '"allow"' && ok "an image is allowed" || no "an image was blocked for its line count"
else
  echo "  - skipped (jq not installed)"
fi

# ── ratchet.sh: fails only when a metric increases ───────────────────────────
echo "ratchet.sh:"
RATCHET="$BIN/../templates/hooks/scripts/ratchet.sh"
make_repo "$TMP/ratchetrepo" >/dev/null
awk 'BEGIN{for(i=0;i<600;i++)print "x"}' > big.py
git add -A && git commit -qm big
bash "$RATCHET" snapshot >/dev/null 2>&1
bash "$RATCHET" check >/dev/null 2>&1
[ "$?" -eq 0 ] && ok "check passes when metrics are unchanged" || no "flat metrics should pass"
awk 'BEGIN{for(i=0;i<700;i++)print "y"}' > big2.py
git add -A && git commit -qm big2
bash "$RATCHET" check >/dev/null 2>&1
[ "$?" -eq 1 ] && ok "check fails when debt increases" || no "increased debt should fail"

# ── adopt: error messages name the problem, not just the usage ───────────────
echo "adopt errors:"
"$BIN/adopt" --chek 2>&1 | grep -q "unknown option '--chek'" \
  && ok "an unknown flag is echoed back by name" \
  || no "unknown flag should be named in the error"

# outside a git repo adopt scores \$PWD on purpose; it must SAY so, or a
# mistyped path reads as a real 0/6 report on the repo the user meant
mkdir -p "$TMP/notgit" && (cd "$TMP/notgit" && "$BIN/adopt" --check 2>&1) \
  | grep -q "not inside a git repo" \
  && ok "a non-git folder is labelled, not scored silently" \
  || no "non-git checkup should say it is not a git repo"

(cd "$ROOT" && "$BIN/adopt" --check 2>&1) | grep -q "not inside a git repo" \
  && no "the non-git note must not appear inside a real repo" \
  || ok "a real repo shows no non-git note"

# the note goes to humans only — --json is a public contract (STD-01..06)
mkdir -p "$TMP/notgit2" && (cd "$TMP/notgit2" && "$BIN/adopt" --check --json 2>/dev/null) \
  | head -1 | grep -q '^{"repo"' \
  && ok "--json stays pure JSON outside a git repo" \
  || no "--json must not be polluted by the non-git note"

# a fix log whose entries lack the §2 fields is one nobody can query — say so,
# but never move the score: the STD-* ids are a public contract
mkdir -p "$TMP/thinlog" && cd "$TMP/thinlog" && git init -q >/dev/null 2>&1
printf '# x\n## Keep in sync\n- a\n' > AGENTS.md
printf '@AGENTS.md\n' > CLAUDE.md
printf '.env\n' > .gitignore
mkdir -p docs/solutions
printf -- '---\ntags: [a]\ndate: 2026-01-01\n---\n\n## Problem\nx\n' > docs/solutions/drifted.md
"$BIN/adopt" --check 2>&1 | grep -q 'missing required frontmatter' \
  && ok "a fix-log entry missing §2 fields is reported" \
  || no "drifted fix-log frontmatter should be reported"
[ "$("$BIN/adopt" --check --json 2>/dev/null | sed 's/.*"score":\([0-9]*\).*/\1/')" = "6" ] \
  && ok "a drifted fix log still scores 6/6 (score is not moved)" \
  || no "the frontmatter note must not change the score"

# every failing check names a concrete fix — a scorecard that only says what is
# absent makes the reader guess the remedy
mkdir -p "$TMP/fixtext"
out="$(cd "$TMP/fixtext" && "$BIN/adopt" --check 2>&1)"
printf '%s' "$out" | grep -q 'what to fix' \
  && ok "a failing check prints a 'what to fix' block" \
  || no "failing checks must print remediation text"
n=$(printf '%s\n' "$out" | grep -cE '^   . STD-0[1-6] [^ ].*')
[ "$n" = "6" ] \
  && ok "all six failing checks each get their own fix line" \
  || no "expected 6 non-empty fix lines on an empty folder, got $n"
printf '%s' "$out" | grep -q "STD-05 add '.env' to .gitignore" \
  && ok "a fix line names the actual remedy, not just the id" \
  || no "STD-05 must print its remediation text"
printf '%s' "$out" | grep -q 'AGENTS.md — the one welcome note' \
  && ok "the scorecard still prints plain-English labels, not raw ids" \
  || no "row() must print the label, not the check id"
(cd "$ROOT" && "$BIN/adopt" --check 2>&1) | grep -q 'what to fix' \
  && no "a 6/6 repo must not print a fix block" \
  || ok "a fully-passing repo prints no fix block"

# the shipped templates are scaffolding, not the repo's own entries. Use a
# deliberately THIN EXAMPLE-* file: the real templates carry full frontmatter, so
# copying them would pass whether or not the name-based exclusion works.
printf -- '---\nmodule: m\ntags: [a]\nproblem_type: bug\ndate: 2026-01-01\n---\n' > docs/solutions/drifted.md
printf -- '---\ntags: [a]\n---\n' > docs/solutions/EXAMPLE-thin.md
"$BIN/adopt" --check 2>&1 | grep -q 'missing required frontmatter' \
  && no "EXAMPLE-* templates must not count as drifted entries" \
  || ok "shipped EXAMPLE-* templates don't trigger the frontmatter note"

# §5: agent involvement is never invisible, even under a human author line
make_repo "$TMP/adoptcommit" >/dev/null
"$BIN/adopt" --yes >/dev/null 2>&1
git log -1 --format='%B' 2>/dev/null | grep -qi '^Assisted-by:' \
  && ok "adopt's commit carries an agent-authorship trailer" \
  || no "adopt commit must disclose agent authorship (STANDARD.md §5)"

# "deletes nothing" is the promise adopt makes on screen; hold it to that
git log -1 --shortstat 2>/dev/null | grep -q 'deletion' \
  && no "adopt must not delete lines when adopting an existing repo" \
  || ok "adopt only adds when adopting a repo that already has files"

# it saves exactly what it touched: work you had already staged is still yours
make_repo "$TMP/adoptstaged" >/dev/null
printf 'notes\n' > CLAUDE.md && git add CLAUDE.md && git commit -qm notes
echo mine > mine.txt && git add mine.txt
"$BIN/adopt" --yes >/dev/null 2>&1
git show --name-only --format= HEAD | grep -qx AGENTS.md && ! git show --name-only --format= HEAD | grep -qx mine.txt \
  && [ "$(git status --porcelain)" = "A  mine.txt" ] \
  && ok "adopt commits only its own files" || no "adopt's commit is wrong; left over: $(git status --porcelain | tr '\n' ' ')"

# the secret guard must land where git looks, which in a linked worktree is the main repo
make_repo "$TMP/adoptwtmain" >/dev/null
git worktree add -q "$TMP/adoptwt" -b adoptwt && cd "$TMP/adoptwt" || exit 1
"$BIN/adopt" --yes >/dev/null 2>&1
[ -x "$(git rev-parse --git-path hooks)/pre-commit" ] \
  && ok "the secret guard works from a linked worktree" || no "the guard is not where git looks for hooks"
make_repo "$TMP/adoptshared" >/dev/null
mkdir "$TMP/sharedhooks" && git config core.hooksPath "$TMP/sharedhooks"
"$BIN/adopt" --yes >"$TMP/adoptshared.out" 2>&1
[ -z "$(ls "$TMP/sharedhooks")" ] && ! grep -q '✓ installed' "$TMP/adoptshared.out" \
  && ok "adopt leaves a shared hooks folder alone" || no "adopt wrote to core.hooksPath, or claimed an install git ignores"

# ── doc-gate-check: AGENTS.md commands stay pinned to the CI gates ───────────
echo "doc-gate-check:"
GATE_SRC="$BIN/doc-gate-check"
(cd "$ROOT" && "$GATE_SRC") >/dev/null 2>&1 \
  && ok "this repo's documented commands match its CI gates" \
  || no "doc/CI drift: $( (cd "$ROOT" && "$GATE_SRC") 2>&1 | tail -2 | tr '\n' ' ')"

# a fixture repo lets us prove the failure paths, not just the happy one
gate_fixture() {   # $1 = dir; copies the real repo's doc + workflow
  rm -rf "$1"; mkdir -p "$1/bin" "$1/.github/workflows"
  cp "$GATE_SRC" "$1/bin/"
  cp "$ROOT/AGENTS.md" "$1/AGENTS.md"
  cp "$ROOT/.github/workflows/ci.yml" "$1/.github/workflows/ci.yml"
  # its own git root, so the script's "am I in my own repo?" guard is satisfied
  git -C "$1" init -q 2>/dev/null
}

gate_fixture "$TMP/gate-drift"
# CI grows a path that AGENTS.md never learns about
sed 's|^\( *\)shellcheck -S warning \(bin/\*.*\)$|\1shellcheck -S warning \2 scripts/new/*.sh|' \
  "$TMP/gate-drift/.github/workflows/ci.yml" > "$TMP/gate-drift/.github/workflows/ci.new" \
  && mv "$TMP/gate-drift/.github/workflows/ci.new" "$TMP/gate-drift/.github/workflows/ci.yml"
(cd "$TMP/gate-drift" && bin/doc-gate-check) >/dev/null 2>&1
[ "$?" -eq 1 ] && ok "drift between AGENTS.md and ci.yml fails" || no "drift should fail"

gate_fixture "$TMP/gate-absent"
# both sides lose the command: an absent gate must fail, never compare "" = ""
printf '# no commands here\n' > "$TMP/gate-absent/AGENTS.md"
printf 'jobs: {}\n' > "$TMP/gate-absent/.github/workflows/ci.yml"
(cd "$TMP/gate-absent" && bin/doc-gate-check) >/dev/null 2>&1
[ "$?" -eq 1 ] && ok "a missing gate on both sides fails (no empty-match pass)" \
  || no "both-empty should fail, not pass"

gate_files_fixture() {   # $1 = dir; a fixture with the real globbable trees
  rm -rf "$1"; mkdir -p "$1/.github/workflows"
  cp -R "$ROOT/bin" "$ROOT/tests" "$ROOT/templates" "$ROOT/install.sh" "$1/"
  cp "$ROOT/AGENTS.md" "$1/AGENTS.md"
  cp "$ROOT/.github/workflows/ci.yml" "$1/.github/workflows/ci.yml"
  git -C "$1" init -q 2>/dev/null
}

gate_files_fixture "$TMP/gate-narrow"
# the doc quietly stops claiming a directory CI still checks
sed 's|^(for f in bin/.*|(for f in bin/* install.sh templates/hooks/scripts/*.sh templates/git/hooks/pre-commit; do bash -n "$f"; done)|' \
  "$TMP/gate-narrow/AGENTS.md" > "$TMP/gate-narrow/A" && mv "$TMP/gate-narrow/A" "$TMP/gate-narrow/AGENTS.md"
(cd "$TMP/gate-narrow" && bin/doc-gate-check) >/dev/null 2>&1
[ "$?" -eq 1 ] && ok "a doc that covers fewer files than CI fails" \
  || no "narrowed doc coverage should fail"

# `bash -n a b c` parses only a, so the documented command must loop. Run the
# command exactly as AGENTS.md gives it, with a broken script that isn't first.
gate_files_fixture "$TMP/gate-broken"
doc_syntax="$(grep -m1 -E '^\(?(for f in bin|bash -n )' "$TMP/gate-broken/AGENTS.md")"
(cd "$TMP/gate-broken" && bash -c "$doc_syntax") >/dev/null 2>&1 \
  && ok "the documented syntax command passes on clean scripts" \
  || no "documented syntax command should pass on a clean tree"
echo 'if ((' >> "$TMP/gate-broken/install.sh"
(cd "$TMP/gate-broken" && bash -c "$doc_syntax") >/dev/null 2>&1 \
  && no "documented syntax command missed a broken script" \
  || ok "the documented syntax command catches a broken script that isn't first"

# run from another repo it must refuse, not silently report on its own tree:
# a plausible "ok" about a repo the caller isn't looking at is the worst answer
make_repo "$TMP/foreign" >/dev/null
"$BIN/doc-gate-check" >/dev/null 2>&1
[ "$?" -eq 2 ] && ok "doc-gate-check refuses to run against a foreign repo" \
  || no "running outside its own repo must exit 2, not report ok"

gate_files_fixture "$TMP/gate-widen"
# a hook added later must be covered without anyone editing the command
echo 'if ((' > "$TMP/gate-widen/templates/git/hooks/pre-push"
(cd "$TMP/gate-widen" && bash -c "$doc_syntax") >/dev/null 2>&1 \
  && no "a new git hook is not covered by the documented command" \
  || ok "the documented syntax command covers a new git hook"

# ── CI's personal-config guard reads every tracked file ──────────────────────
# Runs the step's own script from ci.yml against a repo with a planted address.
echo "personal-config guard:"
guard="$(awk '/Guard against personal config/{f=1} f&&r&&/^ {0,9}[^ ]/{exit} r{print} f&&/run: \|/{r=1}' "$ROOT/.github/workflows/ci.yml")"
make_repo "$TMP/guardrepo"
bash -c "$guard" >/dev/null 2>&1 && ok "a clean repo passes" || no "the guard failed a clean repo"
mkdir bin && printf '#!/bin/bash\n# someone@%s.com\n' gmail > bin/tool && git add -A
bash -c "$guard" >/dev/null 2>&1 && no "an address in an extensionless script got through" \
                                 || ok "an address in an extensionless script fails"

# ── absence-check: zero hits ≠ absent unless the repo owns the surface ───────
echo "absence-check:"
ac_repo="$TMP/acrepo"
mkdir -p "$ac_repo/src"
printf 'export function requireAuth(){}\n' > "$ac_repo/src/auth.ts"
printf 'const x = 1\n'                      > "$ac_repo/src/app.ts"

state(){ "$BIN/absence-check" --json "$1" "$2" | sed -E 's/.*"state":"([^"]+)".*/\1/'; }

[ "$(state 'requireAuth' "$ac_repo")" = "CONFIRMED" ] \
  && ok "a found control is CONFIRMED" || no "requireAuth should be CONFIRMED"

# a search that could not run is not a search that found nothing
"$BIN/absence-check" 'requireAuth(' "$ac_repo" >/dev/null 2>&1 \
  && no "an invalid pattern got a verdict" || ok "an invalid pattern is an error, not NOT_FOUND"
if command -v jq >/dev/null 2>&1; then
  { "$BIN/absence-check" --json --controls "$ac_repo"; "$BIN/absence-check" --json 'say "\(hi\)"' "$ac_repo"; } \
    | jq -es 'length==7 and .[6].pattern=="say \"\\(hi\\)\""' >/dev/null 2>&1 \
    && ok "--json is valid JSON for every pattern" || no "--json printed broken JSON"
fi

# off-source control, no IaC in the repo → UNVERIFIED, never a false NOT_FOUND
line="$("$BIN/absence-check" --controls "$ac_repo" | awk '$1=="backups"{print $2}')"
[ "$line" = "UNVERIFIED" ] \
  && ok "an off-source control with no IaC is UNVERIFIED, not absent" \
  || no "backups with no IaC should be UNVERIFIED, got: $line"

# on-source control: its absence in app code IS evidence, so NOT_FOUND even w/o IaC
line="$("$BIN/absence-check" --controls "$ac_repo" | awk '$1=="rate-limit"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "an on-source control missing from app code is NOT_FOUND without IaC" \
  || no "rate-limit with no IaC should be NOT_FOUND, got: $line"

# add IaC → the repo now owns that surface → the same miss becomes NOT_FOUND
printf 'FROM node:20\n' > "$ac_repo/Dockerfile"
line="$("$BIN/absence-check" --controls "$ac_repo" | awk '$1=="backups"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "the same miss becomes NOT_FOUND once the repo ships IaC" \
  || no "backups with IaC should be NOT_FOUND, got: $line"

# the script must not report its own control literals as a match. bin/ holds no
# scannable source (bash isn't in the include list), so assert on the hit count,
# not the verdict — an empty scope is UNVERIFIED regardless of self-matching.
hits="$("$BIN/absence-check" --json 'RateLimiter' "$BIN" | sed -E 's/.*"hits":([0-9]+).*/\1/')"
[ "$hits" = "0" ] \
  && ok "scanning bin/ does not self-match the control patterns" \
  || no "absence-check should exclude itself from the scan, got hits=$hits"

# a real control token that lives ONLY in docs and a *.test file must not
# confirm the control: scope is application source, not the whole text tree.
mkdir -p "$ac_repo/docs"
printf 'Someday run pg_dump nightly.\n'            > "$ac_repo/docs/plan.md"
printf "it('runs pg_dump', () => {})\n"            > "$ac_repo/src/sync.test.ts"
line="$("$BIN/absence-check" --controls "$ac_repo" | awk '$1=="backups"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "a real control token only in docs/test files does not confirm it" \
  || no "docs/test-fixture mentions should not confirm a control, got: $line"

# but the same token in real source DOES confirm it
printf 'import { exec } from "child_process"; exec("pg_dump db")\n' > "$ac_repo/src/backup.ts"
line="$("$BIN/absence-check" --controls "$ac_repo" | awk '$1=="backups"{print $2}')"
[ "$line" = "CONFIRMED" ] \
  && ok "the same token in application source confirms the control" \
  || no "a control in src should be CONFIRMED, got: $line"

# false NOT_FOUND is the tool's worst failure, and it does NOT claim to prevent
# it: a control present but written in a form no pattern matches reads NOT_FOUND.
# This test documents that honestly — an auth check via a name the pattern misses
# is not confirmed, so NOT_FOUND must never be read as "the control is absent".
fn_repo="$TMP/acrepo-fn"
mkdir -p "$fn_repo/src"
printf 'export function gateRequest(u){ return u.session }\n' > "$fn_repo/src/guard.ts"
[ "$(state 'gateRequest' "$fn_repo")" = "CONFIRMED" ] \
  && ok "the control exists (found by its real name)" \
  || no "gateRequest should be findable by its own name"
line="$("$BIN/absence-check" --controls "$fn_repo" | awk '$1=="auth"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "a present control the patterns miss reads NOT_FOUND (a known limit, not proof of absence)" \
  || no "auth via an unmatched name should be NOT_FOUND, got: $line"

# substring guard: `joi` must not match inside `join`. This exact false positive
# (379 junk hits) is what an earlier loose pattern produced on a real repo.
sub_repo="$TMP/acrepo-sub"
mkdir -p "$sub_repo/src"
printf "const s = ['a','b'].join('+')\n" > "$sub_repo/src/util.ts"
line="$("$BIN/absence-check" --controls "$sub_repo" | awk '$1=="input-valid"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "the input-valid pattern does not match 'joi' inside 'join'" \
  || no "join() must not confirm input-valid, got: $line"

# auth must confirm on code, not on the word 'authenticate' in a comment/string
prose_repo="$TMP/acrepo-prose"
mkdir -p "$prose_repo/src"
printf '# users never need to re-authenticate here\nconst msg = "please authenticate soon"\n' \
  > "$prose_repo/src/notes.ts"
line="$("$BIN/absence-check" --controls "$prose_repo" | awk '$1=="auth"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "auth does not confirm on the word in comments/strings" \
  || no "auth prose-only should be NOT_FOUND, got: $line"

# inline OAuth credential handling is a secrets control, not a false NOT_FOUND
oauth_repo="$TMP/acrepo-oauth"
mkdir -p "$oauth_repo/src"
printf 'from google.oauth2 import service_account\nflow = InstalledAppFlow.from_client_secrets_file(p)\n' \
  > "$oauth_repo/src/auth.py"
printf 'FROM python:3.12\n' > "$oauth_repo/Dockerfile"
line="$("$BIN/absence-check" --controls "$oauth_repo" | awk '$1=="secrets-mgr"{print $2}')"
[ "$line" = "CONFIRMED" ] \
  && ok "inline OAuth credential handling confirms secrets, not a false NOT_FOUND" \
  || no "service_account/InstalledAppFlow should confirm secrets, got: $line"

# a control that lives ONLY in a test file (any language convention) must not
# confirm: a test exercising retry is not the source having rate limiting. The
# citation would mislead even when the verdict happens to be right elsewhere.
test_repo="$TMP/acrepo-tests"
mkdir -p "$test_repo/src"
printf 'export const app = 1\n'                    > "$test_repo/src/app.ts"  # real source, so scope isn't empty
printf 'def test_retry():\n    assert rate_limit(3)\n' > "$test_repo/src/test_retry.py"
printf 'fn rate_limit_test() { let _ = rate_limit(); }\n' > "$test_repo/src/limiter_test.rs"
line="$("$BIN/absence-check" --controls "$test_repo" | awk '$1=="rate-limit"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "a control only in test files (py/rs) does not confirm it" \
  || no "test-only rate_limit should be NOT_FOUND, got: $line"

# empty scope: a repo whose only code is in excluded dirs (scripts/) was never
# scanned, so NOT_FOUND would be a false absence — every verdict must be
# UNVERIFIED. Distinguishes "looked, found nothing" from "had nothing to look at".
empty_repo="$TMP/acrepo-empty"
mkdir -p "$empty_repo/scripts"
printf 'def requireAuth(): pass\n' > "$empty_repo/scripts/only-here.py"  # in an excluded dir
line="$("$BIN/absence-check" --controls "$empty_repo" | awk '$1=="auth"{print $2}')"
[ "$line" = "UNVERIFIED" ] \
  && ok "no scannable source makes every verdict UNVERIFIED, not a false NOT_FOUND" \
  || no "empty-scope auth should be UNVERIFIED, got: $line"

# and once real source exists, the same repo reports NOT_FOUND honestly
printf 'const x = 1\n' > "$empty_repo/app.ts"
line="$("$BIN/absence-check" --controls "$empty_repo" | awk '$1=="auth"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "with scannable source present, a missing control is NOT_FOUND" \
  || no "with source, empty-scope auth should be NOT_FOUND, got: $line"

# a bundled chunk (minified vendor code) is not the app's source: a control name
# inside chunk-*.mjs or a Resources/ app bundle must not confirm a control.
bundle_repo="$TMP/acrepo-bundle"
mkdir -p "$bundle_repo/src" "$bundle_repo/public/chunks"   # not dist/, which is skipped by name
printf 'const x=1\n' > "$bundle_repo/src/app.ts"  # real source so scope isn't empty
printf 'var a=service_account,b=client_secret\n' > "$bundle_repo/public/chunk-24HTWSHD.mjs"
printf 'var a=service_account,b=client_secret\n' > "$bundle_repo/public/chunks/vendor.js"
# the chunk is excluded, so this must NOT be CONFIRMED. With no IaC and secrets
# being off-source, the honest verdict is UNVERIFIED — the point is it's not a
# false CONFIRMED off a bundled file.
line="$("$BIN/absence-check" --controls "$bundle_repo" | awk '$1=="secrets-mgr"{print $2}')"
[ "$line" != "CONFIRMED" ] \
  && ok "a control name in a bundled chunk does not confirm it (got $line)" \
  || no "chunk-*.mjs should not confirm secrets, got: $line"

# 'point-in-time' in a code comment is not a PITR backup control
pit_repo="$TMP/acrepo-pit"
mkdir -p "$pit_repo/src"
printf '// returns a consistent point-in-time view of the store\nexport const q = 1\n' \
  > "$pit_repo/src/store.ts"
printf 'FROM node:20\n' > "$pit_repo/Dockerfile"
line="$("$BIN/absence-check" --controls "$pit_repo" | awk '$1=="backups"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "'point-in-time' in a comment does not confirm a backup control" \
  || no "point-in-time comment should be NOT_FOUND, got: $line"

# vendored third-party code (an installed Obsidian plugin bundle) is not the
# repo's own source: a control inside .obsidian/plugins/*/main.js must not confirm.
vend_repo="$TMP/acrepo-vendored"
mkdir -p "$vend_repo/.obsidian/plugins/thino" "$vend_repo/src"
printf 'export const app = 1\n'                 > "$vend_repo/src/app.ts"  # real source
printf 'function requireAuth(){return isAuthenticated()}\n' > "$vend_repo/.obsidian/plugins/thino/main.js"
line="$("$BIN/absence-check" --controls "$vend_repo" | awk '$1=="auth"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "a control in a vendored .obsidian plugin does not confirm it" \
  || no ".obsidian/plugins should not confirm auth, got: $line"

# a bundled test corpus (sample projects used as fixtures) is not the tool's
# own source: a control inside assets/test-corpus/ must not confirm.
corpus_repo="$TMP/acrepo-corpus"
mkdir -p "$corpus_repo/assets/test-corpus/sample/src" "$corpus_repo/src"
printf 'export const app = 1\n'      > "$corpus_repo/src/app.ts"  # real source
printf 'import { z } from "zod"\n'   > "$corpus_repo/assets/test-corpus/sample/src/Root.tsx"
line="$("$BIN/absence-check" --controls "$corpus_repo" | awk '$1=="input-valid"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "a control in a bundled test-corpus fixture does not confirm it" \
  || no "test-corpus should not confirm input-valid, got: $line"

# a library's examples/ dir is demo code, not the library's own controls; and a
# Django-style single-file tests.py is test code. Neither should confirm when
# the control is absent from the actual source.
demo_repo="$TMP/acrepo-demo"
mkdir -p "$demo_repo/examples" "$demo_repo/src"
printf 'export const lib = 1\n'                        > "$demo_repo/src/index.ts"  # real source, no control
printf 'import { rateLimit } from "x"\nrateLimit()\n'  > "$demo_repo/examples/server.ts"
printf 'def test_x():\n    authenticate(u)\n'           > "$demo_repo/src/tests.py"
line="$("$BIN/absence-check" --controls "$demo_repo" | awk '$1=="rate-limit"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "a control only in examples/ does not confirm it" \
  || no "examples/ should not confirm rate-limit, got: $line"
line="$("$BIN/absence-check" --controls "$demo_repo" | awk '$1=="auth"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "a control only in a single-file tests.py does not confirm it" \
  || no "tests.py should not confirm auth, got: $line"

# a minified vendor bundle (swagger-ui) is not the app's source: it is skipped
# by the *-bundle.js file exclude, not by excluding the static/ dir — static/
# holds real first-party source in many stacks and must stay in scope.
static_repo="$TMP/acrepo-static"
mkdir -p "$static_repo/app/static" "$static_repo/app"
printf 'const app = 1\n'                             > "$static_repo/app/main.ts"  # real source
printf 'var x=authenticate,y=service_account\n'      > "$static_repo/app/static/swagger-ui-bundle.js"
line="$("$BIN/absence-check" --controls "$static_repo" | awk '$1=="auth"{print $2}')"
[ "$line" = "NOT_FOUND" ] \
  && ok "a vendor bundle in static/ does not confirm a control" \
  || no "static/ bundle should not confirm auth, got: $line"
# real hand-written source inside static/ must still be scanned — excluding the
# dir by name would turn a real control into a false NOT_FOUND
printf 'export function requireAuth(){}\n' > "$static_repo/app/static/guard.ts"
line="$("$BIN/absence-check" --controls "$static_repo" | awk '$1=="auth"{print $2}')"
[ "$line" = "CONFIRMED" ] \
  && ok "real source inside static/ is still scanned" \
  || no "real auth in static/ should be CONFIRMED, got: $line"

# the secrets pattern must not match the CORS header ALLOW_CREDENTIALS, but must
# still match a real credential path/file token.
cors_repo="$TMP/acrepo-cors"
mkdir -p "$cors_repo/src"
printf 'headers.remove(ACCESS_CONTROL_ALLOW_CREDENTIALS)\n' > "$cors_repo/src/cors.rs"
printf 'FROM rust:1\n' > "$cors_repo/Dockerfile"
line="$("$BIN/absence-check" --controls "$cors_repo" | awk '$1=="secrets-mgr"{print $2}')"
[ "$line" != "CONFIRMED" ] \
  && ok "ALLOW_CREDENTIALS (a CORS header) does not confirm secrets (got $line)" \
  || no "CORS ALLOW_CREDENTIALS should not confirm secrets, got: $line"
printf 'GOOGLE_CREDENTIALS_PATH = env("x")\n' > "$cors_repo/src/creds.py"
line="$("$BIN/absence-check" --controls "$cors_repo" | awk '$1=="secrets-mgr"{print $2}')"
[ "$line" = "CONFIRMED" ] \
  && ok "a real CREDENTIALS_PATH token still confirms secrets" \
  || no "CREDENTIALS_PATH should confirm secrets, got: $line"

# ── gh-check: judge who git and gh log in as, not which account is active ────
echo "gh-check:"
make_repo "$TMP/ownerrepo"
git remote add origin https://github.com/owner-b/x.git
mkdir -p "$TMP/ghshim"
cat > "$TMP/ghshim/gh" <<'SHIM'
#!/bin/bash
case "$1 $2" in
  "auth status") printf '  Logged in to github.com account owner-a (keyring)\n  - Active account: true\n' ;;
  "api user")    echo "$FAKE_LOGIN" ;;
esac
SHIM
chmod +x "$TMP/ghshim/gh"
git config credential.helper '!f(){ echo username=$FAKE_GIT; echo password=x; }; f'
check(){ FAKE_GIT="$1" FAKE_LOGIN="$2" PATH="$TMP/ghshim:$PATH" "$BIN/gh-check" >/dev/null 2>&1; }
check owner-b owner-b && ok "passes when git and gh both use the owner" || no "per-repo login reported as mismatch"
check owner-a owner-b && no "wrong git login accepted" || ok "fails when git uses another account"
check owner-b owner-a && no "wrong gh login accepted" || ok "fails when gh uses another account"

make_repo "$TMP/ghroot1/app"; git remote add origin https://github.com/owner-a/app.git
make_repo "$TMP/ghroot2/lib"; git remote add origin https://github.com/owner-b/lib.git
out="$(AGENT_STD_ROOTS="$TMP/ghroot1:$TMP/ghroot2" PATH="$TMP/ghshim:$PATH" "$BIN/gh-check" --list)"
echo "$out" | grep -q '^    app$' && echo "$out" | grep -q '^    lib$' \
  && ok "--list covers every AGENT_STD_ROOTS root" || no "--list missed a root: $out"

# ── decisions: every Decision: line is shown once, until marked read ─────────
echo "decisions:"
R="$TMP/dec-repos"; mkdir -p "$R"
dcommit(){ # dcommit <repo> <unix time> <message>
  [ -d "$R/$1/.git" ] || git init -q "$R/$1"
  GIT_COMMITTER_DATE="@$2 +0000" GIT_AUTHOR_DATE="@$2 +0000" \
    git -C "$R/$1" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "$3"
}
de(){ AGENT_STD_ROOTS="$R" "$BIN/decisions" "$@" > "$TMP/de-out" 2>&1; }
said(){ grep -qF -- "$1" "$TMP/de-out"; }
de && no "no repos at all was reported as nothing to read" || ok "finding no repos is an error, not good news"
git init -q "$R/empty"; de && said "Nothing new" && ! said "could not read" \
  && ok "a repo with no commits has nothing to read" || no "empty: $(cat "$TMP/de-out")"
de "done"; said "Nothing to mark" && ok "done before any list marks nothing" || no "early done: $(cat "$TMP/de-out")"
dcommit shop 1000 "feat: a

Decision: ten tries, not a picture puzzle. Easy to undo.
Decision: drop the old address, not keep both,
because nobody called it. Hard to undo.

Co-Authored-By: X <x@example.com>"
dcommit blog 2000 "docs: explain the Decision: line"
dcommit blog 3000 "feat: b

Decision: one page, not three. Easy to undo."
de && said "3 decisions" && ok "finds every decision line in every repo" || no "count: $(cat "$TMP/de-out")"
said "because nobody called it. Hard to undo." && ! said "Co-Authored" \
  && ok "a line that wraps stays whole, and ends there" || no "wrap: $(cat "$TMP/de-out")"
[ "$(grep -n 'old address' "$TMP/de-out" | cut -d: -f1)" -lt "$(grep -n 'one page' "$TMP/de-out" | cut -d: -f1)" ] \
  && ok "the hard ones come first" || no "order: $(cat "$TMP/de-out")"
said "blog, 1970-01-01, commit" && ok "each says its repo, day, and commit" || no "where: $(cat "$TMP/de-out")"
de; said "3 decisions" && ok "looking does not mark them read" || no "read by looking: $(cat "$TMP/de-out")"
dcommit shop 2500 "feat: c

Decision: arrived after the list, with an older date. Hard to undo."
de "done"; de; said "1 decision " && said "arrived after" \
  && ok "one that arrives late with an old date is still shown" || no "late: $(cat "$TMP/de-out")"
de "done"; de; said "Nothing new" && ok "done clears what was shown" || no "clear: $(cat "$TMP/de-out")"
de --all; said "4 decisions" && ok "--all still shows everything" || no "all: $(cat "$TMP/de-out")"
git -C "$R/shop" worktree add -q "$R/shop-copy" -b copy 2>/dev/null
de --all; said "4 decisions" && ok "a worktree does not count them twice" || no "worktree: $(cat "$TMP/de-out")"
mkdir -p "$R/broken/.git"; de; said "could not read broken" && ok "a repo it cannot read is named" || no "broken: $(cat "$TMP/de-out")"
de dnoe && no "a typo was accepted" || ok "a typo is an error"

# ── friction: repeats group, closes stick, and a returning problem is flagged ─
echo "friction:"
make_repo "$TMP/fricrepo"
git worktree add -q "$TMP/fricwt" -b fricwt
F="$HOME/.config/agent-standard/friction.tsv"
"$BIN/friction" log "No \`timeout\` on macOS" -w "wrote a loop" >/dev/null
"$BIN/friction" log "Hook is broken" -p high >/dev/null
out="$(cd "$TMP/fricwt" && "$BIN/friction" log "no timeout on MACOS!" -w "$(printf 'tab\there\nnewline')")"
echo "$out" | grep -q 'seen 2 time' && ok "titles that differ only in case or punctuation group" \
  || no "titles should group, got: $out"
[ "$(awk -F'\t' 'NF!=9' "$F" | grep -c .)" = 0 ] && [ "$(grep -c . "$F")" = 3 ] \
  && ok "tabs and newlines in a report cannot break the log" || no "log rows malformed"
[ "$(awk -F'\t' '$4!="fricrepo"' "$F" | grep -c .)" = 0 ] \
  && ok "a worktree reports the main repo's name" || no "worktree repo name wrong"
out="$("$BIN/friction" list)"
echo "$out" | head -1 | grep -q '^2 open, 0 closed. 2 of 3 reports had a workaround' \
  && [ "$(echo "$out" | grep -E '^[0-9a-f]{8}' | head -1 | grep -c '2x')" = 1 ] \
  && ok "list counts reports and puts the most frequent first" || no "list wrong: $out"
id="$(echo "$out" | awk '/timeout/{print $1}' | head -1)"
"$BIN/friction" close "$id" >/dev/null 2>&1 && no "close must require the fix" || ok "close requires the fix"
"$BIN/friction" close "${id:0:6}" "added a wrapper" >/dev/null
"$BIN/friction" list | grep -q "$id" && no "closed problem still listed" || ok "a closed problem leaves the list"
"$BIN/friction" log "$id" >/dev/null
"$BIN/friction" list | grep -q "$id.*came back after a fix" \
  && ok "a closed problem that returns is flagged" || no "returning problem not flagged"
"$BIN/friction" log "small thing" -p low >/dev/null
"$BIN/friction" list | grep -q '1x  low  small thing' && ok "a low priority is shown" || no "low priority not shown"
"$BIN/friction" log "x y" -p urgent >/dev/null 2>&1 && no "bad priority accepted" || ok "a bad priority is refused"
"$BIN/friction" log 00000000 >/dev/null 2>&1 && no "unknown id logged as a title" || ok "an unknown id is refused"
"$BIN/friction" log "-w" "oops" >/dev/null 2>&1 && no "missing title accepted" || ok "a missing title is refused"
mode="$(stat -c %a "$F" 2>/dev/null || stat -f %Lp "$F")"
[ "$mode" = 600 ] && ok "the log is readable only by its owner" || no "log mode is $mode"
[ -z "$(git -C "$TMP/fricrepo" status --porcelain)" ] && ok "the repo is untouched" || no "friction wrote to the repo"
: > "$F"; for n in 1 2 3 4 5 6 7 8; do "$BIN/friction" log "parallel report" >/dev/null & done; wait
[ "$(awk -F'\t' 'NF==9' "$F" | grep -c .)" = 8 ] && ok "parallel agents do not lose reports" || no "parallel writes lost"
grep -q "/friction log" "$HOME"/.config/agent-standard/crew/*.prompt \
  && ok "crew tells its agents to log friction" || no "crew prompt lacks friction"

echo ""
echo "passed: $pass, failed: $fail"
[ "$fail" -eq 0 ]
