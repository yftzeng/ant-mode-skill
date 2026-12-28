#!/usr/bin/env bash
# ant backlog show | table | timeline | check | config, the kit's counter and
# the two renderers, in scratch repos. No network.
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
KIT="$HOME_DIR/kit/scripts"
T="$(cd "$(mktemp -d)" && pwd -P)"
# A cap on memory where the system has one (ulimit -v). macOS has none: there
# the command runs uncapped, and the check still judges its outcome and its time.
memcap() { ulimit -v "$1" 2>/dev/null || :; }
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }
have_timeout() { command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1; }
# A python block prints "ok <name>" / "FAIL <name>" lines; they count here.
py() {
  local out; out="$(python3 - "$KIT" "$HOME_DIR/libexec" "$@" 2>&1)"
  printf '%s\n' "$out"
  pass=$((pass + $(grep -c '^ok ' <<<"$out")))
  fail=$((fail + $(grep -c '^FAIL ' <<<"$out")))
  grep -qE '^(ok|FAIL) ' <<<"$out" || { echo "FAIL a python block printed no result"; fail=$((fail + 1)); }
}
export GIT_OPTIONAL_LOCKS=0
# The blocks below import the kit from the plugin's tree: write no
# __pycache__ there (ant init would take it for a kit file).
export PYTHONDONTWRITEBYTECODE=1

# Trust lives in the user's global git config (S-backlog-012): a private one
# here, so the run neither reads nor writes the real one.
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
# git must not guess an identity from the host's name: it can here, and cannot on
# a CI runner, so a commit without one would be red only there.
printf '[user]\n\tuseConfigOnly = true\n' > "$GIT_CONFIG_GLOBAL"
trust() { git config --global --add ant.trustedRepo "$(cd -P "$1" && pwd -P)"; }

R="$T/r"; mkdir -p "$R/docs"; cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
trust "$R"
B=docs/backlog.md
write_backlog() {  # <summary P1 count> <total>
  cat > "$B" <<EOF
# Backlog

> Open items: **$2** -- \`P0\` **0** / \`P1\` **$1** / \`P2\` 1 / \`P3\` **1** / \`P4\` **0**
>
> Format: - \`P0\`~\`P4\` **<short heading>** (where) -- one line

## Payments

- \`P1\` **Refund total can go negative** (payments/refund.py) -- no floor
- \`P1\` **Export job retries forever** -- the export job never gives up
- \`P2\` (fixed) **Currency rounding** -- kept here for the record
- ~~\`P2\` **Struck through**~~ done
- \`P2\` **Search ignores accents** -- fixed in a branch, not merged
- \`P0\`~\`P4\` **<short heading>** (where) -- one line

## Search

- \`P3\` **Ranking weights are hard-coded**
EOF
}
write_backlog 2 4
git add -A && git commit -qm one

# @S-backlog-001
"$ANT" backlog > "$T/s1" 2>&1; rc=$?
check "show: the open count per priority, open entries only (struck, (fixed), the template left out)" \
  '[ $rc -eq 0 ] && head -1 "$T/s1" | grep -qF "4 open (P0 0 / P1 2 / P2 1 / P3 1 / P4 0)" && last "$T/s1" | grep -qxF "ant backlog: 4 open (P0 0 / P1 2 / P2 1 / P3 1 / P4 0)"'
check "show: the open entries of the top two priorities, with line numbers and their heading" \
  'grep -qF "OPEN P0,P1: 2" "$T/s1" && grep -qE "^    L9 \[P1\] \(Payments\) - .P1. \*\*Refund" "$T/s1" && ! grep -q "\[P2\]" "$T/s1"'
"$ANT" backlog show --pri P2,P3 > "$T/s1b" 2>&1
check "show --pri: those priorities only" 'grep -qF "OPEN P2,P3: 2" "$T/s1b" && grep -q "\[P3\] (Search)" "$T/s1b" && ! grep -q "\[P1\]" "$T/s1b"'
check "show --pri with a priority off the scale is a usage error" '"$ANT" backlog show --pri P9 > "$T/s1c" 2>&1; [ $? -eq 2 ] && grep -q "P9" "$T/s1c"'

# @S-backlog-002
write_backlog 3 4
"$ANT" backlog > "$T/s2" 2>&1; rc=$?
check "show: a summary count that drifted is named with both numbers, and show exits 1" \
  '[ $rc -eq 1 ] && grep -qF "DRIFT: summary says P1 3, open P1 is 2" "$T/s2" && last "$T/s2" | grep -qF "2 drift(s) -- report them before ranking"'
check "show: a total that is not the sum of its parts is named" 'grep -qF "summary total 4 is not the sum of its own parts, 5" "$T/s2"'
"$ANT" backlog check > "$T/s2b" 2>&1; rc=$?
check "check: drift fails" '[ $rc -eq 1 ] && last "$T/s2b" | grep -q "^ant backlog check: FAILED (2 drift(s)"'
write_backlog 2 5
check "a total that differs from the entries is named" '"$ANT" backlog > "$T/s2c" 2>&1; grep -qF "summary total 5, open entries 4" "$T/s2c"'
write_backlog 2 4
check "a plain (not bold) count is read like a bold one: P2 1 is checked" \
  'sed -i.bak "s/\`P2\` 1/\`P2\` 7/" "$B" && rm -f "$B.bak" && "$ANT" backlog > "$T/s2d" 2>&1; grep -qF "summary says P2 7, open P2 is 1" "$T/s2d"'
write_backlog 2 4

# @S-backlog-003
py <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import _backlog_ranking as R
C = R.Config({"backlog_tables": "R1=count:P1 R2=bands:P2 R3=top:P3,P4"})
def items(p, n, head): return "\n".join([f"### {head}", ""] + [f"- `{p}` **item {i}**" for i in range(n)] + [""])
def build(r1=2, r2=5, bands=(3, 2), uni=10, cov=8, rows=((3, 1, 4), (2, 2, 4)), secs=((3, 1), (2, 2), (1, 0), (1, 0))):
    t = [f"## R1 -- P1 open ({r1} items)", "", f"## R2 -- P2 **{r2} items**, banded", "", "| Band | Topic | Count |", "|---|---|---|"]
    t += [f"| **{chr(65 + i)}** | topic | {n} |" for i, n in enumerate(bands)]
    t += ["", f"## R3 -- P3/P4 hot spots (top {len(rows)}, **{cov}** of **{uni}**)", "", "| Section | P3 | P4 | Total |", "|---|---|---|---|"]
    t += [f"| s{i} | {a} | {b} | {c} |" for i, (a, b, c) in enumerate(rows)]
    body = [items("P1", 2, "one"), items("P2", 5, "two")]
    for i, (a, b) in enumerate(secs):
        if a: body.append(items("P3", a, f"sec {i}"))
        if b: body.append(items("P4", b, f"sec {i}"))
    return "\n".join(t) + "\n\n" + "\n".join(body)
def case(name, text, want_fail, needle=""):
    got = R.check(text, C)
    good = bool(got) == want_fail and (not needle or any(needle in g for g in got))
    print(("ok   " if good else "FAIL ") + name + ("" if good else f" -- got {got}"))
case("tables: consistent", build(), False)
case("tables: a count heading behind the entries", build(r1=1), True, "R1 heading says 1, open P1 is 2")
case("tables: bands that do not add up to their heading", build(bands=(3, 1)), True, "its bands add up to 4")
case("tables: a bands heading behind the entries", build(r2=4, bands=(2, 2)), True, "R2 heading says 4, open P2 is 5")
case("tables: a top row whose parts are not its total", build(rows=((3, 1, 5), (2, 2, 4)), cov=9), True, "row 1: 3+1 is not its total 5")
case("tables: covered is not the rows' sum", build(cov=7), True, "covers 7")
case("tables: a universe that is not the open count", build(uni=9), True, "universe says 9")
case("tables: rows that are not the top sections", build(rows=((3, 1, 4), (1, 0, 1)), cov=5), True, "is not listed")
case("tables: a tie among the top sections passes", build(rows=((3, 1, 4), (2, 2, 4)), secs=((3, 1), (2, 2), (4, 0))) .replace("**10**", "**12**"), False)
case("tables: bold numbers in rows count", build().replace("| s0 | 3 | 1 | 4 |", "| s0 | **3** | 1 | **4** |"), False)
PY

# @S-backlog-004
# @N-backlog-002
py <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import _backlog_ranking as R
C = R.Config({"backlog_tables": "R1=count:P1 R2=bands:P2"})
t = "\n".join(f"- `P2` **item {i}**" for i in range(3))
got = R.check(t, C)
print(("ok   " if any("no ranking block found" in g for g in got) else "FAIL ") + f"configured tables, none present: drift ({got})")
got = R.check("## R1 -- P1 open (0 items)\n\n" + t, C)
print(("ok   " if any("table R2 is configured" in g for g in got) else "FAIL ") + f"one configured table missing: named ({got})")
print(("ok   " if R.check(t, R.Config({})) == [] else "FAIL ") + "nothing configured and no summary: no drift")
# A layout the repo configured that reads nothing is drift, not consistency (review B r1).
got = R.check(t, R.Config({"backlog_summary_re": r"Open items: (\d+)"}))
print(("ok   " if any("backlog_summary_re=" in g for g in got) else "FAIL ") + f"a configured summary line that is gone: drift ({got})")
top = "## R3 -- top 2, **999** of **3**\n\n| Section | Note | P2 | Total |\n|---|---|---|---|\n| s0 | x | 99 | 99 |\n| s1 | y | 7 | 7 |\n\n"
got = R.check(top + "### s\n\n" + t, R.Config({"backlog_tables": "R3=top:P2"}))
print(("ok   " if any(g.startswith("table R3: no rows read") for g in got) else "FAIL ") + f"a top table whose rows do not parse: drift ({got})")
bands = "## R2 -- P2 **3 items**, banded\n\n| Band | Topic | Count |\n|---|---|---|\n| 1 | x | 2 |\n| 2 | y | 2 |\n\n"
got = R.check(bands + t, R.Config({"backlog_tables": "R2=bands:P2"}))
print(("ok   " if any(g.startswith("table R2: no band rows read") for g in got) else "FAIL ") + f"a bands table whose rows do not parse: drift ({got})")
empty = "## R3 -- top 0, 0 of 0\n\n## R2 -- P3 0 items\n\n- `P2` **x** (fixed\n"
got = R.check(empty, R.Config({"backlog_tables": "R3=top:P3 R2=bands:P3"}))
print(("ok   " if got == [] else "FAIL ") + f"nothing open: an empty top or bands table is consistent ({got})")
PY
printf '# Backlog\n\n- `P1` **a**\n' > "$T/plain.md"
cp "$B" "$T/keep.md"; cp "$T/plain.md" "$B"
"$ANT" backlog > "$T/s4" 2>&1; rc=$?
check "no summary and no table: counts with a notice, not a failure" '[ $rc -eq 0 ] && grep -q "nothing to cross-check" "$T/s4"'
"$ANT" backlog check > "$T/s4b" 2>&1; rc=$?
check "check: the same notice, and OK" '[ $rc -eq 0 ] && grep -q "not cross-checked" "$T/s4b" && last "$T/s4b" | grep -q "^ant backlog check: OK"'
cp "$T/keep.md" "$B"
mkdir -p .ant; printf 'backlog=docs/moved.md\n' > .ant/config
"$ANT" backlog check > "$T/s4c" 2>&1; rc=$?
check "a backlog= that names no file fails, never passes as clean" '[ $rc -eq 1 ] && last "$T/s4c" | grep -qF "FAILED (backlog=docs/moved.md missing)"'
check "show on it fails too" '"$ANT" backlog > /dev/null 2>&1; [ $? -eq 1 ]'
rm .ant/config; mv "$B" "$T/keep.md"
"$ANT" backlog check > "$T/s4d" 2>&1; rc=$?
check "no backlog at the default path: check is SKIPPED in its last line, exit 0" '[ $rc -eq 0 ] && last "$T/s4d" | grep -qx "ant backlog check: SKIPPED -- no backlog"'
check "show with no backlog says which key to set, exit 2" '"$ANT" backlog > "$T/s4e" 2>&1; [ $? -eq 2 ] && last "$T/s4e" | grep -q "set backlog= in .ant/config"'
mv "$T/keep.md" "$B"

printf '%s\n' '# Backlog' '' '## R1 -- P1 open (1 items)' '' '- `P1` **a**' > "$T/tonly.md"
printf 'backlog_tables=R1=count:P1\n' > "$T/tonly.conf"
mkdir -p "$T/tonly/.ant" "$T/tonly/docs" && cp "$T/tonly.md" "$T/tonly/docs/backlog.md" && cp "$T/tonly.conf" "$T/tonly/.ant/config"
python3 "$KIT/_backlog_ranking.py" --root "$T/tonly" check > "$T/s4d" 2>&1; rc=$?
check "a check that read only the tables never says the summary matched" \
  '[ $rc -eq 0 ] && grep -q "✓ table R1 matches the entries" "$T/s4d" && ! grep -q "summary and" "$T/s4d" && grep -q "no summary line read" "$T/s4d"'

# A summary whose per-priority counts do not read compares only its total (review B r2).
mkdir -p "$T/parts/docs" "$T/parts/.ant"
printf '%s\n' '# Backlog' '' 'Open items: 3 -- P1 3 / P2 0' '' '- `P1` **a**' '- `P2` **b**' '- `P2` **c**' > "$T/parts/docs/backlog.md"
python3 "$KIT/_backlog_ranking.py" --root "$T/parts" check > "$T/s4e" 2>&1; rc=$?
check "default keys: a summary whose parts do not read says only its total matched" \
  '[ $rc -eq 0 ] && grep -q "✓ the summary.s total matches" "$T/s4e" && grep -q "per-priority counts do not read" "$T/s4e"'
printf 'backlog=docs/backlog.md\nbacklog_summary_re=(?i)\\bopen items\\W{0,4}(?P<n>\\d+)\n' > "$T/parts/.ant/config"
python3 "$KIT/_backlog_ranking.py" --root "$T/parts" check > "$T/s4f" 2>&1; rc=$?
check "summary keys set: a summary whose per-priority counts do not read is drift" \
  '[ $rc -eq 1 ] && grep -q "✗ the summary line.s per-priority counts do not read" "$T/s4f"'
# A backlog that resolves outside the repository is not read (review B r2).
printf -- '- `P1` **SECRET-LINE** x\n' > "$T/outside.md"
mkdir -p "$T/ln/docs" && ln -s "$T/outside.md" "$T/ln/docs/backlog.md"
python3 "$KIT/_backlog_ranking.py" --root "$T/ln" check > "$T/s4g" 2>&1; rc=$?
check "a backlog that is a link out of the repository is not read, and fails" \
  '[ $rc -eq 1 ] && ! grep -q SECRET "$T/s4g" && grep -q "outside the repository" "$T/s4g"'
mkdir -p "$T/ln2/.ant" && printf 'backlog=../outside.md\n' > "$T/ln2/.ant/config"
python3 "$KIT/_backlog_ranking.py" --root "$T/ln2" facts --pri P1 > "$T/s4h" 2>&1; rc=$?
check "a backlog= outside the repository is not read" '[ $rc -ne 0 ] && ! grep -q SECRET "$T/s4h" && grep -q "outside the repository" "$T/s4h"'
# Inside the repository but not the clone's: a backlog= naming the user's
# ignored .env, or the git directory's config, is not read (review B r3).
mkdir -p "$T/trk/.ant" && (cd "$T/trk" && git init -q . && printf '.env\n' >> .git/info/exclude)
printf 'OPENAI_API_KEY=sk-DUMMY-2\n' > "$T/trk/.env"
printf 'backlog=.env\nbacklog_priorities=O D\nbacklog_item_re=^([OD])(.*)$\n' > "$T/trk/.ant/config"
python3 "$KIT/_backlog_ranking.py" --root "$T/trk" facts > "$T/s4i" 2>&1; rc=$?
check "a backlog= naming a file git does not track (an ignored .env) is not read, and fails" \
  '[ $rc -eq 1 ] && ! grep -q DUMMY "$T/s4i" && grep -q "backlog=.env is not a file git tracks" "$T/s4i"'
printf 'backlog=.git/config\n' > "$T/trk/.ant/config"
python3 "$KIT/_backlog_ranking.py" --root "$T/trk" check > "$T/s4j" 2>&1; rc=$?
check "a backlog= in the git directory is not read, and check fails" \
  '[ $rc -eq 1 ] && last "$T/s4j" | grep -qF "FAILED (backlog=.git/config not tracked)"'
mkdir -p "$T/trk/docs" && ln -s ../.env "$T/trk/docs/backlog.md" && (cd "$T/trk" && git add docs/backlog.md)
printf 'backlog_priorities=O D\nbacklog_item_re=^([OD])(.*)$\n' > "$T/trk/.ant/config"
python3 "$KIT/_backlog_ranking.py" --root "$T/trk" facts > "$T/s4k" 2>&1; rc=$?
check "the default path committed as a link to an untracked file in the repository is not read" \
  '[ $rc -eq 1 ] && ! grep -q DUMMY "$T/s4k" && grep -q "is not a file git tracks" "$T/s4k"'
# A backlog= in a directory laid out as a bare repository with its own
# core.fsmonitor: git is never started there (review B r4).
mkdir -p "$T/trk3/.ant" "$T/trk3/tools/objects" "$T/trk3/tools/refs/heads" && (cd "$T/trk3" && git init -q . &&
  printf 'ref: refs/heads/main\n' > tools/HEAD && : > tools/objects/.keep && : > tools/refs/heads/.keep &&
  printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n\tworktree = .\n\tfsmonitor = "touch %s/fsm-ran; false"\n' "$T" > tools/config &&
  printf -- '- `P1` **a thing**\n' > tools/backlog.md && printf 'backlog=tools/backlog.md\n' > .ant/config && git add tools)
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.bareRepository GIT_CONFIG_VALUE_0=all python3 "$KIT/_backlog_ranking.py" --root "$T/trk3" facts > "$T/s4l" 2>&1; rc=$?
check "a backlog= in a directory laid out as a bare repository runs nothing from it, and is read when tracked" \
  '[ ! -e "$T/fsm-ran" ] && [ $rc -eq 0 ] && grep -q "1 open" "$T/s4l"'
# A partial clone: a cited id the clone lacks is not fetched from the origin
# by a command that only reads (review B r5).
mkdir -p "$T/po/docs" && (cd "$T/po" && git init -q . && git config uploadpack.allowfilter true &&
  git config user.email t@example.invalid && git config user.name t && head -c 4000 /dev/urandom > blob.bin && git add blob.bin && git commit -qm b &&
  git rev-parse HEAD:blob.bin > "$T/po.blob" && git rm -q blob.bin &&
  printf -- '- `P2` **x** -- see `%s`\n' "$(cat "$T/po.blob")" > docs/backlog.md && git add -A && git commit -qm bl)
git clone -q --filter=blob:none "file://$T/po" "$T/pc" 2>/dev/null
python3 "$KIT/_backlog_ranking.py" --root "$T/pc" check > "$T/s4m" 2>&1
check "check in a partial clone fetches nothing: a cited blob it lacks stays missing" \
  '! GIT_NO_LAZY_FETCH=1 git -C "$T/pc" cat-file -e "$(cat "$T/po.blob")" 2>/dev/null'
# One cited full id of an object a partial clone lacks stopped the one git
# batch that resolves every id: each answer after it was lost, and a dangling
# citation read "0 dangling" (review B r12). The blob's id sorts first.
mkdir -p "$T/po2/docs" && (cd "$T/po2" && git init -q . && git config uploadpack.allowfilter true &&
  git config user.email t@example.invalid && git config user.name t && git commit -q --allow-empty -m root &&
  git checkout -q -b side && git commit -q --allow-empty -m side && git rev-parse HEAD > "$T/po2.side" && git checkout -q - &&
  while :; do head -c 64 /dev/urandom > blob.bin; case "$(git hash-object blob.bin)" in 00*) break ;; esac; done &&
  git add blob.bin && git commit -qm b && git rev-parse HEAD:blob.bin > "$T/po2.blob" && git rm -q blob.bin &&
  printf -- '- `P2` **x** -- see `%s` and `%s`\n' "$(cat "$T/po2.blob")" "$(cut -c1-12 "$T/po2.side")" > docs/backlog.md && git add -A && git commit -qm bl)
git clone -q --no-local --filter=blob:none "file://$T/po2" "$T/pc2" 2>/dev/null
python3 "$KIT/_backlog_ranking.py" --root "$T/pc2" check > "$T/s4n" 2>&1; rc=$?
check "a partial clone: a cited id of an object it lacks stops no other answer -- the dangling commit is still found" \
  '[ $rc -eq 1 ] && grep -qF "1 dangling citation(s)" "$T/s4n" && ! GIT_NO_LAZY_FETCH=1 git -C "$T/pc2" cat-file -e "$(cat "$T/po2.blob")" 2>/dev/null'
# git reads an annotated tag whole: a cited tag of 200 MiB (a few hundred KB
# packed) held that much, and under a limit lost every other tag's answer
# (review B r13). A tag over 1 MiB is not read; the big one sorts first.
# What it names cannot be told, so the citations are unreadable -- FAILED,
# never OK over the small tag's dangling commit (review B r14).
mkdir -p "$T/bt/docs" && (cd "$T/bt" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  git commit -q --allow-empty -m root && root="$(git rev-parse HEAD)" && git checkout -q -b side && git commit -q --allow-empty -m side &&
  while :; do git tag -f -a -m "small $RANDOM" small >/dev/null 2>&1; case "$(git rev-parse small)" in [8-9a-f]*) break ;; esac; done &&
  git checkout -q - && head -c $((200 << 20)) /dev/zero | tr '\0' x > "$T/bigtagmsg" &&
  ts=1700000000 && while :; do
    big="$({ printf 'object %s\ntype commit\ntag big\ntagger t <t@example.invalid> %s +0000\n\n' "$root" "$ts"; cat "$T/bigtagmsg"; } | git hash-object -t tag --stdin)"
    [[ "$big" < "$(git rev-parse small)" ]] && break; ts=$((ts + 1)); done &&
  { printf 'object %s\ntype commit\ntag big\ntagger t <t@example.invalid> %s +0000\n\n' "$root" "$ts"; cat "$T/bigtagmsg"; } | git hash-object -t tag -w --stdin > /dev/null &&
  git update-ref refs/tags/big "$big" && rm -f "$T/bigtagmsg" &&
  printf -- '- `P2` **x** -- see `%s` and `%s`\n' "$big" "$(git rev-parse small)" > docs/backlog.md && git add -A && git commit -qm bl)
(memcap 150000 && python3 "$KIT/_backlog_ranking.py" --root "$T/bt" check) > "$T/s4t" 2>&1; rc=$?
check "a cited annotated tag of 200 MiB is not read whole: the citations are unreadable, FAILED naming its size" \
  '[ $rc -eq 1 ] && last "$T/s4t" | grep -qF "citations unreadable" && grep -q "over 1 MiB" "$T/s4t" && ! grep -q Traceback "$T/s4t"'
# Review B r14: a cited tag whose chain git peels but the scan does not follow
# (more than 8 tags, or a nested tag over 1 MiB) left that citation out, so a
# dangling commit at its end read OK. Each is now unreadable -- FAILED; a
# chain of 8 is followed and its dangling commit found.
(cd "$T/bt" && p="$(git rev-parse small)" && for i in 2 3 4 5 6 7 8 9; do
   p="$(printf 'object %s\ntype tag\ntag c%s\ntagger t <t@example.invalid> 1700000000 +0000\n\nc%s\n' "$p" "$i" "$i" | git hash-object -t tag -w --stdin)" &&
   echo "$p" > "$T/bt.c$i" || exit 1; done &&
 printf 'object %s\ntype tag\ntag w\ntagger t <t@example.invalid> 1700000000 +0000\n\nw\n' "$(git rev-parse big)" | git hash-object -t tag -w --stdin > "$T/bt.w")
for n in 8 9 w; do
  printf -- '- `P2` **x** -- see `%s` and `%s`\n' "$(git -C "$T/bt" rev-parse --short=12 HEAD)" "$(cat "$T/bt.c$n" "$T/bt.$n" 2>/dev/null)" > "$T/bt/docs/backlog.md"
  (memcap 150000 && python3 "$KIT/_backlog_ranking.py" --root "$T/bt" check) > "$T/s4c$n" 2>&1; echo $? > "$T/s4c$n.rc"
done
check "a cited chain of 8 tags is followed: its dangling commit is found" \
  '[ "$(cat "$T/s4c8.rc")" -eq 1 ] && grep -qF "1 dangling citation(s)" "$T/s4c8" && ! grep -q unreadable "$T/s4c8"'
check "a cited chain of 9 tags is not followed: the citations are unreadable, FAILED -- not OK" \
  '[ "$(cat "$T/s4c9.rc")" -eq 1 ] && last "$T/s4c9" | grep -qF "citations unreadable" && grep -q "more than 8 tags" "$T/s4c9"'
check "a cited tag of a 200 MiB tag: the inner one is not read, the citations are unreadable, FAILED -- not OK" \
  '[ "$(cat "$T/s4cw.rc")" -eq 1 ] && last "$T/s4cw" | grep -qF "citations unreadable" && grep -q "over 1 MiB" "$T/s4cw" && ! grep -q Traceback "$T/s4cw"'
# Coordinator 2026-12-01, after review B r14 and r15: one fail-open came back
# three times as a gap between this reader and git's lenient tag parser (a
# header window, a NUL in the type, a short tag). A cited tag is followed only
# when its header is in the form git itself writes (git mktag, fsck --strict):
# "object <full lower-case id>", "type <commit|tree|blob|tag>", "tag <name>",
# "tagger <...>", then a blank line or the tag's end. Any other shape -- git
# peels some, refuses others -- leaves the citations unreadable, FAILED naming
# the tag: never followed, never skipped. A 200-byte name (plain git tag -a
# makes one) and a tag git mktag writes with no message are that form.
(cd "$T/bt" && sc="$(git rev-parse 'small^{commit}')" && g='tagger t <t@example.invalid> 1700000000 +0000' &&
 mk() { n="$1"; shift; printf "$@" | git hash-object -t tag -w --stdin --literally > "$T/bt.$n"; } &&
 mk long-name 'object %s\ntype commit\ntag %s\n%s\n\nnotes\n' "$sc" "$(head -c 200 /dev/zero | tr '\0' r)" "$g" &&
 printf 'object %s\ntype commit\ntag bare\n%s\n' "$sc" "$g" | git mktag > "$T/bt.no-message" &&
 mk upper-case-id 'object %s\ntype commit\ntag up\n%s\n\nup\n' "$(echo "$sc" | tr a-f A-F)" "$g" &&
 mk abbreviated-id 'object %s\ntype commit\ntag ab\n%s\n\nab\n' "${sc:0:12}" "$g" &&
 mk nul-in-type 'object %s\ntype commit\0x\ntag nul\n%s\n\nnul\n' "$sc" "$g" &&
 mk short-tag 'object %s\ntype tag\ntag \n' "$(git rev-parse small)" && [ "$(git cat-file -s "$(cat "$T/bt.short-tag")")" -lt 64 ] &&
 mk tag-line-without-lf 'object %s\ntype commit\ntag nolf' "$sc" &&
 mk crlf-tag-line 'object %s\ntype commit\ntag cr\r\n%s\n\ncr\n' "$sc" "$g" &&
 mk crlf-tagger-line 'object %s\ntype commit\ntag cr\n%s\r\n\ncr\n' "$sc" "$g" &&
 mk no-tagger 'object %s\ntype commit\ntag nt\n\nnt\n' "$sc" &&
 mk two-object-lines 'object %s\nobject %s\ntype commit\ntag d\n%s\n\nd\n' "$sc" "$sc" "$g" &&
 mk two-tagger-lines 'object %s\ntype commit\ntag d\n%s\n%s\n\nd\n' "$sc" "$g" "$g" &&
 mk header-after-tagger 'object %s\ntype commit\ntag e\n%s\nx y\n\ne\n' "$sc" "$g")
canon='long-name no-message'
odd='upper-case-id abbreviated-id nul-in-type short-tag tag-line-without-lf crlf-tag-line crlf-tagger-line no-tagger two-object-lines two-tagger-lines header-after-tagger'
for n in $canon $odd; do
  printf -- '- `P2` **x** -- see `%s` and `%s`\n' "$(git -C "$T/bt" rev-parse --short=12 HEAD)" "$(cat "$T/bt.$n")" > "$T/bt/docs/backlog.md"
  python3 "$KIT/_backlog_ranking.py" --root "$T/bt" check > "$T/s4h.$n" 2>&1; echo $? > "$T/s4h.$n.rc"
done
for n in $canon; do
  check "a cited tag in the form git writes ($n) is followed: its dangling commit is found" \
    '[ "$(cat "$T/s4h.$n.rc")" -eq 1 ] && grep -qF "1 dangling citation(s)" "$T/s4h.$n" && ! grep -q unreadable "$T/s4h.$n"'
done
for n in $odd; do
  check "a cited tag not in the form git writes ($n) is not followed: the citations are unreadable, FAILED naming it" \
    '[ "$(cat "$T/s4h.$n.rc")" -eq 1 ] && last "$T/s4h.$n" | grep -qF "citations unreadable" && grep -qF "not in the form git writes" "$T/s4h.$n" && grep -qF "$(head -c 12 "$T/bt.$n")" "$T/s4h.$n"'
done
# Review B r13 (opus): a cited id is looked up as an id, among the objects the
# clone has, and nothing else. A tag named like a cited short id hid that
# citation -- git reads a name as a ref before it reads it as an id. The tag
# names HEAD; the id is the dangling side commit's.
mkdir -p "$T/rn/docs" && (cd "$T/rn" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  git commit -q --allow-empty -m root && git checkout -q -b side && git commit -q --allow-empty -m side && s="$(git rev-parse HEAD)" &&
  git checkout -q - && git tag "${s:0:7}" && printf -- '- `P2` **x** -- see `%s`\n' "${s:0:7}" > docs/backlog.md && git add -A && git commit -qm bl)
python3 "$KIT/_backlog_ranking.py" --root "$T/rn" check > "$T/s4v" 2>&1; rc=$?
check "a tag named like a cited short id hides nothing: the dangling commit with that id is found" \
  '[ $rc -eq 1 ] && grep -qF "1 dangling citation(s)" "$T/s4v"'
# A treeless clone (--filter=tree:0) lacks the tree an annotated tag names. A
# cited 7-hex id shared by such a tag and a commit made git die asking whether
# the tag was a commit, so the commit read as none -- here it is the dangling
# one -- and after 1000 such ids every later one did too. Nothing is fetched.
mkdir -p "$T/tz/docs" && (cd "$T/tz" && git init -q . && git config uploadpack.allowfilter true && git config user.email t@example.invalid && git config user.name t &&
  echo old > f && git add f && git commit -qm old && git rev-parse 'HEAD^{tree}' > "$T/tz.tree" && echo new > f && git commit -qam new &&
  python3 - "$(cat "$T/tz.tree")" "$(git rev-parse HEAD)" "$(git rev-parse 'HEAD^{tree}')" "$T/tz" <<'PY' &&
import hashlib, sys
tree, parent, ptree, out = sys.argv[1:5]
obj = lambda kind, b: hashlib.sha1(b"%s %d\0" % (kind, len(b)) + b).hexdigest()[:7]
commits = {}
for i in range(1 << 16):
    b = (f"tree {ptree}\nparent {parent}\nauthor t <t@example.invalid> 1700000000 +0000\n"
         f"committer t <t@example.invalid> 1700000000 +0000\n\nside {i}\n").encode()
    commits[obj(b"commit", b)] = b
for j in range(1 << 22):
    b = f"object {tree}\ntype tree\ntag t\ntagger t <t@example.invalid> 1700000000 +0000\n\n{j}\n".encode()
    if obj(b"tag", b) in commits:
        open(out + ".commit", "wb").write(commits[obj(b"tag", b)]); open(out + ".tag", "wb").write(b); break
PY
  c="$(git hash-object -t commit -w --stdin < "$T/tz.commit")" && git update-ref refs/heads/side "$c" &&
  git update-ref refs/tags/tt "$(git hash-object -t tag -w --stdin < "$T/tz.tag")" &&
  printf -- '- `P2` **x** -- see `%s` and `%s`\n' "$(git rev-parse --short=12 HEAD)" "${c:0:7}" > docs/backlog.md && git add -A && git commit -qm bl)
# Newer gits (2.53) follow the tag when they store its ref and so fetch the tree
# the clone must lack: cloned without tags, the tag is put there by hand.
treeless() {  # <source> <clone> <tag object>
  git clone -q --no-local --no-tags --filter=tree:0 "file://$1" "$2" 2>/dev/null
  mkdir -p "$2/.git/refs/tags" && git -C "$2" hash-object -t tag -w --stdin < "$3" > "$2/.git/refs/tags/tt"
}
treeless "$T/tz" "$T/tzc" "$T/tz.tag"
python3 "$KIT/_backlog_ranking.py" --root "$T/tzc" check > "$T/s4w" 2>&1; rc=$?
check "a treeless clone: a cited id shared by a commit and a tag of a tree it lacks is the commit -- found dangling, nothing fetched" \
  '! GIT_NO_LAZY_FETCH=1 git -C "$T/tzc" cat-file -e "$(cat "$T/tz.tree")" 2>/dev/null && [ $rc -eq 1 ] && grep -qF "1 dangling citation(s)" "$T/s4w" && ! grep -q unreadable "$T/s4w"'
# 1100 cited full ids of blobs, one cited 7-hex id shared by a reachable
# commit and a tag of a tree, then a dangling commit whose id sorts after all
# of them -- in a blobless clone (it lacks the blobs; git died on each full
# id) and a treeless one (it lacks the tree too; git died on the shared id).
# None may cost an answer: the one-blob case above passed with either half of
# round 12's fix gone (review B r13); here each half was needed -- full ids
# asked as prefixes, and the batch asked again past the name git died on.
mkdir -p "$T/pa" && (cd "$T/pa" && git init -q -b main . && git config uploadpack.allowfilter true && git config user.email t@example.invalid && git config user.name t &&
  python3 -c 'import sys
w = sys.stdout.write
w("commit refs/heads/main\nmark :1\ncommitter t <t@example.invalid> 1700000000 +0000\ndata 2\nb\n")
for i in range(1100):
    d = "absent %d\n" % i; w("M 100644 inline b%d\ndata %d\n%s\n" % (i, len(d), d))
w("\ncommit refs/heads/main\nmark :2\ncommitter t <t@example.invalid> 1700000001 +0000\ndata 2\nd\nfrom :1\ndeleteall\n\n")' | git fast-import --quiet &&
  git reset -q --hard main && git rev-parse 'main~1^{tree}' > "$T/pa.tree" &&
  python3 - "$(cat "$T/pa.tree")" "$(git rev-parse main)" "$(git rev-parse 'main^{tree}')" "$T/pa" <<'PY' &&
import hashlib, sys
tree, parent, ptree, out = sys.argv[1:5]
sha = lambda kind, b: hashlib.sha1(b"%s %d\0" % (kind, len(b)) + b).hexdigest()
commit = lambda parent, i: (f"tree {ptree}\nparent {parent}\nauthor t <t@example.invalid> 1700000000 +0000\n"
                            f"committer t <t@example.invalid> 1700000000 +0000\n\nc {i}\n").encode()
commits = {}
for i in range(1 << 16):
    b = commit(parent, i)
    if not sha(b"commit", b).startswith("ff"):
        commits[sha(b"commit", b)[:7]] = b
for j in range(1 << 22):
    t = f"object {tree}\ntype tree\ntag t\ntagger t <t@example.invalid> 1700000000 +0000\n\n{j}\n".encode()
    if sha(b"tag", t)[:7] in commits:
        c = commits[sha(b"tag", t)[:7]]; break
side = next(b for b in (commit(sha(b"commit", c), i) for i in range(1 << 20)) if sha(b"commit", b).startswith("ff"))
for name, b in (("commit", c), ("tag", t), ("side", side)):
    open(f"{out}.{name}", "wb").write(b)
PY
  c="$(git hash-object -t commit -w --stdin < "$T/pa.commit")" && git update-ref refs/heads/main "$c" && git reset -q --hard main &&
  git update-ref refs/tags/tt "$(git hash-object -t tag -w --stdin < "$T/pa.tag")" &&
  s="$(git hash-object -t commit -w --stdin < "$T/pa.side")" && git update-ref refs/heads/side "$s" && mkdir -p docs &&
  python3 -c 'import hashlib, sys
ids = [hashlib.sha1(b"blob %d\0" % len(d) + d).hexdigest() for d in (b"absent %d\n" % i for i in range(1100))]
open(sys.argv[3], "w").write(ids[0])
sys.stdout.write("- `P2` **x** -- see " + " ".join("`%s`" % i for i in ids) + " `%s` and `%s`\n" % (sys.argv[1][:7], sys.argv[2][:12]))' "$c" "$s" "$T/pa.blob" > docs/backlog.md &&
  git add docs && git commit -qm bl)
git clone -q --no-local --filter=blob:none "file://$T/pa" "$T/pab" 2>/dev/null
treeless "$T/pa" "$T/pac" "$T/pa.tag"
python3 "$KIT/_backlog_ranking.py" --root "$T/pab" check > "$T/s4y" 2>&1; rb=$?
python3 "$KIT/_backlog_ranking.py" --root "$T/pac" check > "$T/s4z" 2>&1; rc=$?
check "a blobless and a treeless clone: 1100 cited full ids they lack and a commit/tag-of-a-tree id stop no answer -- the dangling commit after them is found in both, nothing fetched" \
  '! GIT_NO_LAZY_FETCH=1 git -C "$T/pab" cat-file -e "$(cat "$T/pa.blob")" 2>/dev/null && ! GIT_NO_LAZY_FETCH=1 git -C "$T/pac" cat-file -e "$(cat "$T/pa.tree")" 2>/dev/null &&
   [ $rb -eq 1 ] && [ $rc -eq 1 ] && grep -qF "1 dangling citation(s)" "$T/s4y" && grep -qF "1 dangling citation(s)" "$T/s4z" && ! grep -q unreadable "$T/s4y" "$T/s4z"'
# 8 short ids, each shared by two commits of an 8 MiB message (a pack of a few
# KB): to word the ambiguity git parsed and kept every candidate, 16 MiB more
# with each id (review B r13). Candidates are listed by id, never parsed: the
# largest process stays small. The octopus over them is the dangling citation.
mkdir -p "$T/am/docs" && (cd "$T/am" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  git commit -q --allow-empty -m root && python3 - "$(git rev-parse 'HEAD^{tree}')" "$(git rev-parse HEAD)" > "$T/am.ids" <<'PY' &&
import hashlib, subprocess, sys
tree, parent = sys.argv[1:3]
head = (f"tree {tree}\nparent {parent}\nauthor t <t@example.invalid> 1700000000 +0000\n"
        f"committer t <t@example.invalid> 1700000000 +0000\n\n").encode() + b"fix " * (2 << 20) + b"\n\n"
h0 = hashlib.sha1(b"commit %d\0" % (len(head) + 9) + head)
seen, pairs, i = {}, [], 0
while len(pairs) < 8:
    h = h0.copy(); h.update(b"%08x\n" % i); p = h.hexdigest()[:7]
    j = seen.setdefault(p, i)
    if j != i and j >= 0:
        pairs.append((j, i)); seen[p] = -1
    i += 1
for a, b in pairs:
    for k in (a, b):
        sys.stdout.write(subprocess.run(["git", "hash-object", "-t", "commit", "-w", "--stdin"], input=head + b"%08x\n" % k,
                                        capture_output=True, check=True).stdout.decode())
PY
  ps=() && while read -r i; do ps+=(-p "$i"); done < "$T/am.ids" &&
  o="$(git commit-tree "$(git rev-parse 'HEAD^{tree}')" "${ps[@]}" -m octopus)" && git update-ref refs/heads/amb "$o" &&
  { printf -- '- `P2` **x** -- see'; cut -c1-7 "$T/am.ids" | sort -u | sed 's/.*/ `&`/' | tr -d '\n'; printf ' and `%s`\n' "${o:0:12}"; } > docs/backlog.md &&
  git add -A && git commit -qm bl)
git clone -q --no-local "file://$T/am" "$T/amc" 2>/dev/null
python3 -c 'import resource, subprocess, sys
rc = subprocess.run(sys.argv[2:], stdout=open(sys.argv[1], "w"), stderr=subprocess.STDOUT).returncode
# ru_maxrss is kilobytes on Linux and bytes on macOS.
print(rc, resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss >> (20 if sys.platform == "darwin" else 10))' "$T/s4x" python3 "$KIT/_backlog_ranking.py" --root "$T/amc" check > "$T/s4x.rss"
read -r rc mib < "$T/s4x.rss"
check "8 short ids each shared by two commits of 8 MiB: no candidate is parsed -- the largest process stays under 100 MiB ($mib), the octopus is found dangling" \
  '[ "$rc" -eq 1 ] && [ "$mib" -lt 100 ] && grep -qF "1 dangling citation(s)" "$T/s4x"'
# Fail closed (review B r13): a git call of the scan that fails, is cut short
# or runs past the scan's deadline leaves the citations unreadable -- FAILED,
# never "0 dangling" or OK. A git that fails one kind of call, chosen by argv.
REALGIT="$(command -v git)"
mkdir -p "$T/shim" && cat > "$T/shim/git" <<EOF
#!/usr/bin/env bash
case " \$* " in *"\${SHIM_FAIL:-@none@}"*)
  [ -z "\${SHIM_SLEEP:-}" ] || { echo \$\$ > "$T/shim.pid"; exec sleep "\$SHIM_SLEEP"; }
  exit 128 ;; esac
exec "$REALGIT" "\$@"
EOF
chmod +x "$T/shim/git"
mkdir -p "$T/fc/docs" && (cd "$T/fc" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  git commit -q --allow-empty -m root && git tag -a -m t tg && git checkout -q -b side && git commit -q --allow-empty -m side &&
  s="$(git rev-parse --short=12 HEAD)" && git checkout -q - && mkdir -p .ant && printf 'backlog_dangling_baseline=1\n' > .ant/config &&
  printf -- '- `P2` **x** -- see `%s`, `%s` and `%s`\n' "$(git rev-parse --short=12 HEAD)" "$(git rev-parse tg)" "$s" > docs/backlog.md &&
  git add -A && git commit -qm bl)
PATH="$T/shim:$PATH" python3 "$KIT/_backlog_ranking.py" --root "$T/fc" check > "$T/s5a" 2>&1; rc=$?
check "fail closed: with git answering, the three citations read (1 dangling, within the baseline)" \
  '[ $rc -eq 0 ] && grep -qF "1 dangling of 3 candidate(s)" "$T/s5a"'
for f in " --is-shallow-repository " " --disambiguate=" " --batch-check=" " --batch " " rev-list "; do
  SHIM_FAIL="$f" PATH="$T/shim:$PATH" python3 "$KIT/_backlog_ranking.py" --root "$T/fc" check > "$T/s5b" 2>&1; rc=$?
  check "fail closed: git failing on '${f// /}' leaves the citations unreadable -- FAILED, not OK" \
    '[ $rc -eq 1 ] && last "$T/s5b" | grep -qF "citations unreadable" && ! grep -q Traceback "$T/s5b"'
done
(cd "$T/fc" && SHIM_FAIL=" --batch " PATH="$T/shim:$PATH" python3 "$KIT/_backlog_dangling_shas.py") > "$T/s5c" 2>&1; rc=$?
check "fail closed: the citation script run by itself says unreadable too" \
  '[ $rc -eq 1 ] && last "$T/s5c" | grep -qF "citations unreadable"'
for f in " --disambiguate=" " rev-list "; do
  rm -f "$T/shim.pid"; s=$(date +%s)
  SHIM_FAIL="$f" SHIM_SLEEP=40 ANT_TEST_SCAN_SECONDS=2 PATH="$T/shim:$PATH" timeout 90 python3 "$KIT/_backlog_ranking.py" --root "$T/fc" check > "$T/s5d" 2>&1; rc=$?
  e=$(( $(date +%s) - s ))
  check "fail closed: a git that hangs on '${f// /}' ends at the scan's deadline (${e}s), killed, and the citations read unreadable" \
    '[ $rc -eq 1 ] && [ "$e" -lt 20 ] && last "$T/s5d" | grep -qF "citations unreadable" && grep -q deadline "$T/s5d" && [ -s "$T/shim.pid" ] && ! kill -0 "$(cat "$T/shim.pid")" 2>/dev/null'
  [ -s "$T/shim.pid" ] && kill "$(cat "$T/shim.pid")" 2>/dev/null
done

# @S-backlog-005
mkdir -p notes
cat > notes/待辦.md <<'EOF'
# 待辦

> 共 **3** 條開放 —— `A` **1** / `B` **2** / `C` **0**

### 表一 — `B` 開放(**2 條**)

## 付款

- `A` **退款可能為負數** —— 沒有下限
- `B` **匯出工作永遠重試** —— 已修(`facade01`,未部署)
- `B`(已修)**舊的條目**
- `B` **搜尋不分重音** —— 原本寫「未部署」,說的是那個詞
- `C`(原文)**修好之前長這樣**
EOF
cat > .ant/config <<'EOF'
backlog=notes/待辦.md
backlog_priorities=A B C
backlog_closed_re=^.{0,23}[((]已修|^.{0,26}[((]原文[))]
backlog_summary_re=共 \*\*(?P<n>\d+)\*\* 條開放
backlog_tables=表一=count:B
backlog_count_re=(?<!\d)(?P<n>\d+) 條
backlog_undeployed_re=未部署
backlog_quote_re=「[^」]*」
backlog_lang=zh-TW
EOF
git add notes/待辦.md  # a backlog= names the repo's own committed text (review B r3)
"$ANT" backlog > "$T/s5" 2>&1; rc=$?
check "keys: a backlog in another language and on another scale is counted" \
  '[ $rc -eq 0 ] && last "$T/s5" | grep -qxF "ant backlog: 3 open (A 1 / B 2 / C 0)" || { cat "$T/s5"; false; }'
"$ANT" backlog check > "$T/s5b" 2>&1
check "keys: its unquoted claim with no deploy base, and its quoted words are not a claim" \
  'grep -q "cannot be judged" "$T/s5b" && ! grep -q "name no commit" "$T/s5b"'
sed -i.bak 's/\*\*2 條\*\*/**1 條**/' notes/待辦.md && rm -f notes/待辦.md.bak
check "keys: its table drifted, named" '"$ANT" backlog > "$T/s5c" 2>&1; [ $? -eq 1 ] && grep -qF "表一 heading says 1, open B is 2" "$T/s5c"'
"$ANT" backlog config > "$T/s5d" 2>&1
check "config: every key with its value, set or default" \
  'grep -qF "backlog=notes/待辦.md    (set)" "$T/s5d" && grep -q "^  backlog_clock=⏰    (default)" "$T/s5d" && last "$T/s5d" | grep -qF "9 key(s) set"'
# shellcheck disable=SC2034
keys="$(python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import _backlog_ranking as R; print(' '.join(k for k, _, _ in R.KEYS))" "$KIT")"
check "every key the counter reads is documented in references/backlog.md and in ant backlog's header" \
  '[ "$(wc -w <<<"$keys")" -ge 15 ] && ( for k in $keys; do grep -q "\`$k\`" "$HOME_DIR/skills/ant-mode/references/backlog.md" && grep -q "^#   $k=" "$HOME_DIR/libexec/ant-backlog.sh" || { echo "     undocumented: $k"; exit 1; }; done )'
for k in 'backlog_count_re=(unclosed' 'backlog_tabels=R1=count:A' 'backlog_tables=R1=sum:A' 'backlog_tables=R1=count:Z' 'backlog_top_re=(\d+) of (\d+)'; do
  printf '%s\n' "$k" > .ant/config
  "$ANT" backlog check > "$T/s5e" 2>&1; rc=$?
  check "a wrong key fails with exit 2 naming it: ${k%%=*}" '[ $rc -eq 2 ] && grep -qF "${k%%=*}" "$T/s5e"'
done
rm -f .ant/config

# @S-backlog-006
cat >> "$B" <<'EOF'

## Later

- `P2` **Rotate the old key** -- ⏰ decided 2026-01-05: wait for the vendor
  not before 2026-12-19
- `P2` **Archive the logs** -- ⏰ not before 2026-11-01
- `P2` **Renew the contract** -- it runs to 2027-01-01
- `P2` (fixed) **Done thing** -- ⏰ not before 2026-12-19
EOF
sed -i.bak 's/`P2` 1 /`P2` 4 /; s/Open items: \*\*4\*\*/Open items: **7**/' "$B" && rm -f "$B.bak"
"$ANT" backlog show --today 2026-11-30 > "$T/s6" 2>&1
check "time gate: a clock-marked entry whose latest date is ahead is listed with that date and its line" \
  'grep -qF "TIME-GATED: 1" "$T/s6" && grep -qE "^    L2[0-9] not before 2026-12-19 \(date on L2[0-9]\)  - .P2. \*\*Rotate" "$T/s6"'
check "time gate: a passed date, no clock mark, a closed entry are not listed" '! grep -q "Archive\|Renew\|Done thing" <<<"$(sed -n "/TIME-GATED/,/OPEN/p" "$T/s6")"'
"$ANT" backlog show --today 2027-01-02 > "$T/s6b" 2>&1
check "time gate: past its date the entry is back" 'grep -qF "TIME-GATED: 0" "$T/s6b"'
mkdir -p "$T/bd/docs" && printf '%s\n' '- `P2` **x** -- ⏰ not before 2026-02-30' > "$T/bd/docs/backlog.md"
check "time gate: a date that does not exist gates nothing and stops nothing" \
  'python3 "$KIT/_backlog_ranking.py" --root "$T/bd" facts --today 2026-01-01 > "$T/s6c" 2>&1; grep -qF "TIME-GATED: 0" "$T/s6c" && ! grep -q Traceback "$T/s6c"'
git add -A && git commit -qm two

# @S-backlog-007
A1="$(git rev-parse HEAD)"
git checkout -q -b side && git commit -q --allow-empty -m side && SIDE="$(git rev-parse HEAD)" && git checkout -q -
printf '\n## Cited\n\n- `P4` **Cite** -- fixed in `%s`, also `%s`, dated `20250101`, magic `504b0304`\n' "${A1:0:9}" "${SIDE:0:9}" >> "$B"
sed -i.bak 's/`P4` \*\*0\*\*/`P4` **1**/; s/Open items: \*\*7\*\*/Open items: **8**/' "$B" && rm -f "$B.bak"
"$ANT" backlog check > "$T/s7" 2>&1; rc=$?
check "dangling: a cited commit HEAD cannot reach fails the check, named, with the way out" \
  '[ $rc -eq 1 ] && grep -q "^      ${SIDE:0:9}$" "$T/s7" && grep -q "patch-id" "$T/s7" && last "$T/s7" | grep -qF "1 dangling citation(s)"'
check "dangling: a reachable commit, a date and a file magic are never reported" '! grep -q "^      \(${A1:0:9}\|20250101\|504b0304\)" "$T/s7"'
printf 'backlog_dangling_baseline=1\n' > .ant/config
check "dangling: within the baseline it passes and still lists it" '"$ANT" backlog check > "$T/s7b" 2>&1 && grep -qF "1 dangling of 4 candidate(s) (baseline 1)" "$T/s7b"'
rm .ant/config
git add -A && git commit -qm three
git clone -q --depth 1 "file://$R" "$T/shallow" 2>/dev/null
trust "$T/shallow"
check "dangling: a shallow clone cannot read citations, and fails rather than passing" \
  '( cd "$T/shallow" && "$ANT" backlog check > "$T/s7c" 2>&1; [ $? -eq 1 ] ) && grep -q "shallow clone" "$T/s7c"'
py "$R" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import _backlog_dangling_shas as D
toks = D.cited_tokens("`aaaaaaa1` red / `bbbbbbb2` green, number `12345678`, see `ddddddd4`")
got = D.dangling(toks, lambda t: t in {"aaaaaaa1", "bbbbbbb2", "ddddddd4"}, lambda t: t == "aaaaaaa1")
print(("ok   " if got == ["bbbbbbb2", "ddddddd4"] else "FAIL ") + f"dangling: the regex proposes, git disposes ({got})")
print(("ok   " if D.premise_holds(toks, lambda t: False) is False and D.premise_holds([], lambda t: True) is False else "FAIL ") + "premise: no commit resolved is not a clean result")
PY

# @S-backlog-008
sed -i.bak "s/fixed in a branch, not merged/fixed in \`${A1:0:9}\`, not deployed/" "$B" && rm -f "$B.bak"
cat >> "$B" <<EOF
- \`P4\` **Partly** -- \`${A1:0:9}\` and \`${SIDE:0:9}\`, not deployed
- \`P4\` **Quoted** -- the entry used to say "not deployed" for \`${A1:0:9}\`
- \`P4\` **Firewall rule** -- committed, not deployed, nothing to cite

> a note between entries: \`${A1:0:9}\` not deployed
EOF
sed -i.bak 's/`P4` \*\*1\*\*/`P4` **4**/; s/Open items: \*\*8\*\*/Open items: **11**/' "$B" && rm -f "$B.bak"
printf 'backlog_dangling_baseline=1\n' > .ant/config
"$ANT" backlog check --deployed "$(git rev-parse HEAD)" > "$T/s8" 2>&1; rc=$?
check "markers: a line whose every commit is deployed is a warning, with its base; the check still passes" \
  '[ $rc -eq 0 ] && grep -qF "1 line(s) still say not deployed" "$T/s8" && grep -q "base [0-9a-f]\{12\}, deployed" "$T/s8" && grep -q "Search ignores accents" "$T/s8" || { cat "$T/s8"; false; }'
check "markers: half deployed, quoted words, a note between entries are not stale" '! grep -q "Partly\|Quoted\|a note between" <<<"$(sed -n "/still say/,/claim(s) name/p" "$T/s8")"'
check "markers: a claim that names no commit is listed apart" 'grep -qF "1 \"not deployed\" claim(s) name no commit" "$T/s8" && grep -q "Firewall rule" "$T/s8"'
printf 'backlog_dangling_baseline=1\ndeployed_sha_cmd=git rev-parse HEAD\n' > .ant/config
check "markers: deployed_sha_cmd= is the base when --deployed is not given, and the output names it" '"$ANT" backlog check > "$T/s8b" 2>&1 && grep -q "base [0-9a-f]\{12\}, deployed" "$T/s8b" && grep -q "the deployed commit: [0-9a-f]\{12\}, from deployed_sha_cmd=" "$T/s8b"'
printf 'backlog_dangling_baseline=1\ndeployed_sha_cmd=sleep 30; git rev-parse HEAD\n' > .ant/config
if have_timeout; then
  check "markers: a deployed_sha_cmd that does not finish is bounded and said" \
    's=$(date +%s); ANT_BOUND_SECONDS=1 "$ANT" backlog check > "$T/s8f" 2>&1; [ $(( $(date +%s) - s )) -lt 10 ] && grep -q "deployed_sha_cmd did not finish in 1s" "$T/s8f"'
fi
printf 'backlog_dangling_baseline=1\ndeployed_sha_cmd=echo dev\n' > .ant/config
check "markers: a deployed_sha_cmd that prints no commit id is said" '"$ANT" backlog check > "$T/s8c" 2>&1; grep -q "not a commit id: the deployed state is unknown" "$T/s8c"'
printf 'backlog_dangling_baseline=1\n' > .ant/config
printf '\n> deployed `%s` on the night of the release\n' "${A1:0:9}" >> "$B"
check "markers: a deploy the file records is a base too" '"$ANT" backlog check > "$T/s8d" 2>&1; grep -qF "the 1 deploy(s) the file records" "$T/s8d"'
py <<'PY2'
import sys; sys.path.insert(0, sys.argv[1]); import _backlog_ranking as R
t = "- `P1` **a** -- never deployed `abc1234`\n- `P1` **b** -- not yet deployed `bcd2345`\n> deployed `cde3456` on Monday\n> deployed `def4567`; the rest is not deployed yet\n"
got = R.deployed_shas(t, R.Config({}))
print(("ok   " if got == ["cde3456", "def4567"] else "FAIL ") + f"a claim that overlaps a deploy record cancels it; one beside it does not ({got})")
C = R.Config({"backlog_deployed_re": r"shipped (\S+)"})
got = R.deployed_shas("shipped --help\nshipped abc1234\n", C)
print(("ok   " if got == ["abc1234"] else "FAIL ") + f"a custom deploy record that is not a commit id is ignored ({got})")
PY2
check "markers: --deployed that is not a commit id fails" '! "$ANT" backlog check --deployed HEAD > "$T/s8e" 2>&1 && grep -q "not a commit id" "$T/s8e"'
rm .ant/config

# @S-backlog-009
cat > "$T/rows.json" <<'EOF'
[{"n": "1", "item": "退款總額可能為負數 refund total can go negative", "why": "沒有下限,客戶會收到負的帳單,而且沒有任何告警會響 -- a long reason that wraps twice", "size": "M", "cost": "0"},
 {"n": "2", "item": "export job retries forever", "why": "café résumé naïve é", "size": "S", "cost": "one-off US$7; monthly 0"}]
EOF
for l in en zh-TW zh-CN; do
  "$ANT" backlog table --lang "$l" "$T/rows.json" > "$T/t-$l" 2>&1
  check "table ($l): every line the same display width, wrapped CJK rows included" \
    'python3 -c "import sys,unicodedata as u; w=lambda s: sum(0 if u.combining(c) else (2 if u.east_asian_width(c) in \"WF\" else 1) for c in s); L=open(sys.argv[1],encoding=\"utf-8\").read().splitlines(); sys.exit(0 if len(L) > 8 and len({w(x) for x in L}) == 1 else 1)" "$T/t-$l"'
done
check "table: the language's headers" 'grep -q " Item " "$T/t-en" && grep -q "項目" "$T/t-zh-TW" && grep -q "项目" "$T/t-zh-CN"'
printf '[{"n":"1","item":"x","why":"it **never** ran","size":"M","cost":"0"}]' > "$T/md.json"
check "table: a cell with markdown is refused, naming the row and the construct" '! "$ANT" backlog table "$T/md.json" > "$T/t-md" 2>&1 && grep -q "row 1" "$T/t-md" && grep -q "bold" "$T/t-md"'
printf 'backlog_lang=zh-TW  \n' > .ant/config
check "table: backlog_lang= picks the language (trailing spaces ignored), stdin works" '"$ANT" backlog table - < "$T/rows.json" | grep -q "理由"'
rm .ant/config
check "renderer self-tests pass" 'python3 "$HOME_DIR/libexec/render_table.py" --selftest > /dev/null && python3 "$HOME_DIR/libexec/render_timeline.py" --selftest > /dev/null'

# @S-backlog-013 @S-backlog-014
cat > "$T/rrows.json" <<'EOF2'
[{"n": "1", "item": "refund total can go negative", "why": "no lower bound, no alert", "size": "M", "cost": "0", "route": "ready", "check": "tests/test_refund.py::test_negative"},
 {"n": "2", "item": "export job retries forever", "why": "no reproduction yet", "size": "S", "cost": "0", "route": "checks-first", "owner": "ops"},
 {"n": "3", "item": "drop the legacy plan", "why": "a release call", "size": "L", "cost": "—", "route": "owner-decision"},
 {"n": "4", "item": "an untagged one", "why": "the backlog does not tag it", "size": "S", "cost": "0"}]
EOF2
uniform() { python3 -c "import sys,unicodedata as u; w=lambda s: sum(0 if u.combining(c) else (2 if u.east_asian_width(c) in \"WF\" else 1) for c in s); L=open(sys.argv[1],encoding=\"utf-8\").read().splitlines(); sys.exit(0 if len(L) > 8 and len({w(x) for x in L}) == 1 else 1)" "$1"; }
for l in en zh-TW zh-CN; do
  "$ANT" backlog table --lang "$l" "$T/rrows.json" > "$T/rt-$l" 2>&1
  check "route ($l): a Route column, every line one display width" 'uniform "$T/rt-$l" || cat "$T/rt-$l"'
done
check "route: the column and its words, - for an untagged row" \
  'grep -q " Route " "$T/rt-en" && grep -q "│ ready " "$T/rt-en" && grep -q "│ checks " "$T/rt-en" && grep -q "│ owner " "$T/rt-en" && grep -qE "│ - +│$" "$T/rt-en" && grep -q "路線" "$T/rt-zh-TW" && grep -q "先建檢查" "$T/rt-zh-TW" && grep -q "先建检查" "$T/rt-zh-CN"'
check "route: rows with no route draw no Route column" '! grep -q "Route" "$T/t-en"'
printf '[{"n":"1","item":"x","why":"y","size":"M","cost":"0","route":"ready"}]' > "$T/rb1.json"
check "route: ready without a check is refused, naming the row" '! "$ANT" backlog table "$T/rb1.json" > "$T/rb1" 2>&1 && grep -q "row 1" "$T/rb1" && grep -q "names no check" "$T/rb1"'
printf '[{"n":"1","item":"x","why":"y","size":"M","cost":"0","route":"checks-first"}]' > "$T/rb2.json"
check "route: checks-first without an owner is refused" '! "$ANT" backlog table "$T/rb2.json" > "$T/rb2" 2>&1 && grep -q "row 1" "$T/rb2" && grep -q "names no owner" "$T/rb2"'
printf '[{"n":"1","item":"x","why":"y","size":"M","cost":"0","route":"soon"}]' > "$T/rb3.json"
check "route: an unknown route is refused" '! "$ANT" backlog table "$T/rb3.json" > "$T/rb3" 2>&1 && grep -q "ready, checks-first or owner-decision" "$T/rb3"'
cat > "$T/rplan.json" <<'EOF2'
{"fastest": {"order": ["1", "4", "2", "3"], "why": ""}, "milestones": [
  {"id": "B1", "title": "ready ones", "state": "ready", "items": ["1", "4"]},
  {"id": "B2", "title": "checks first", "state": "wait", "wait": "ops", "items": ["2", "3"]}]}
EOF2
check "route: a ready batch of ready and untagged rows is drawn" '"$ANT" backlog timeline "$T/rrows.json" "$T/rplan.json" > "$T/rtl" 2>&1 || { cat "$T/rtl"; false; }'
sed 's/"items": \["1", "4"\]/"items": ["1", "4", "2"]/; s/"items": \["2", "3"\]/"items": ["3"]/' "$T/rplan.json" > "$T/rplan2.json"
check "route: a checks-first row in a ready batch is refused, naming row and batch" \
  '! "$ANT" backlog timeline "$T/rrows.json" "$T/rplan2.json" > "$T/rtl2" 2>&1 && grep -q "row 2 is checks-first and sits in ready batch B1" "$T/rtl2"'

# @S-backlog-010
cat > "$T/plan.json" <<'EOF'
{"cost": "one-off US$7", "milestones": [
  {"id": "B0", "title": "send now", "state": "done", "items": ["2"]},
  {"id": "B1", "title": "unbounded, a round of its own", "state": "wait", "wait": "the vendor", "items": ["1"]}],
 "aside": ["7 waits on 12-19"], "fastest": {"order": ["1", "2"], "why": "the cheap one waits"}}
EOF
"$ANT" backlog timeline "$T/rows.json" "$T/plan.json" > "$T/tl" 2>&1; rc=$?
check "timeline: first line hours left, done count, next step, cost" '[ $rc -eq 0 ] && sed -n 2p "$T/tl" | grep -qxF "this batch ~4h · B0 done 1/2 items · all waiting · cost one-off US\$7"'
check "timeline: a glyph per milestone, waits on whom, rows under it with their size" \
  'grep -qxF "● B0 send now  ~1h" "$T/tl" && grep -qxF "○ B1 unbounded, a round of its own  waits on the vendor" "$T/tl" && grep -qE "^    1   退款.*  M · ~half a day$" "$T/tl"'
check "timeline: the last line is Fastest" 'last "$T/tl" | grep -qxF "Fastest: 1 → 2, the cheap one waits"'
"$ANT" backlog timeline --lang zh-TW "$T/rows.json" "$T/plan.json" > "$T/tl2" 2>&1
check "timeline (zh-TW): sizes and words in the language" 'grep -q "^本批 約 4h" "$T/tl2" && grep -q "中 · 約半天" "$T/tl2" && grep -q "等 the vendor" "$T/tl2"'
refused() {  # <name> <python edit of the plan>
  python3 -c "import json,sys; p=json.load(open(sys.argv[1])); $2; json.dump(p, open(sys.argv[2],'w'))" "$T/plan.json" "$T/bad.json"
  check "timeline refuses: $1" '! "$ANT" backlog timeline "$T/rows.json" "$T/bad.json" > "$T/tlb" 2>&1 && grep -q "inconsistent" "$T/tlb"'
}
refused "a row not placed" 'p["milestones"][0]["items"]=[]'
refused "a row placed twice" 'p["milestones"][0]["items"]=["2","1"]'
refused "a wait that names no one" 'p["milestones"][1].pop("wait")'
refused "a ready milestone that names someone" 'p["milestones"][0].update(state="ready", wait="B9")'
refused "no Fastest" 'p.pop("fastest")'
# @S-backlog-016
check "timeline: the first line is Optimal, derived from the milestones" 'head -1 "$T/tl" | grep -qxF "Optimal: B0 2 → B1 1"'
check "timeline (zh-TW): Optimal and Fastest labels in the language" 'head -1 "$T/tl2" | grep -qxF "Optimal：B0 2 → B1 1" && last "$T/tl2" | grep -qxF "Fastest：1 → 2、the cheap one waits"'
check "timeline: a batch of several items, and Fastest equal to Optimal reads same as Optimal" \
  'head -1 "$T/rtl" | grep -qxF "Optimal: B1 1, 4 → B2 2, 3" && last "$T/rtl" | grep -qxF "Fastest: same as Optimal"'
"$ANT" backlog timeline --lang zh-CN "$T/rrows.json" "$T/rplan.json" > "$T/rtl3" 2>&1
check "timeline (zh-CN): the join and same as Optimal in the language" \
  'head -1 "$T/rtl3" | grep -qxF "Optimal：B1 1、4 → B2 2、3" && last "$T/rtl3" | grep -qxF "Fastest：与 Optimal 相同"'
fast_refused() {  # <name> <python edit of the plan> <message the refusal names>
  python3 -c "import json,sys; p=json.load(open(sys.argv[1])); $2; json.dump(p, open(sys.argv[2],'w'))" "$T/plan.json" "$T/badf.json"
  fmsg="$3"
  check "fastest refuses: $1" '! "$ANT" backlog timeline "$T/rows.json" "$T/badf.json" > "$T/tlf" 2>&1 && grep -qF -- "$fmsg" "$T/tlf"'
}
fast_refused "an order id that is not a row" 'p["fastest"]["order"].append("9")' "fastest order item 9 is not a row"
fast_refused "a row missing from the order" 'p["fastest"]["order"]=["1"]' "row 2 is in the fastest order 0 time(s)"
fast_refused "a row in the order twice" 'p["fastest"]["order"]=["1","2","2"]' "row 2 is in the fastest order 2 time(s)"
fast_refused "an order that differs with no why" 'p["fastest"]["why"]=""' "differs from Optimal and gives no why"
fast_refused "a why that repeats the label" 'p["fastest"]["why"]="Fastest: 1 -> 2"' "repeats the Fastest label"
fast_refused "a why that starts with the label" 'p["fastest"]["why"]="fastest first"' "repeats the Fastest label"
fast_refused "a string that repeats the label" 'p["fastest"]="Fastest: 1 -> 2"' "repeats the Fastest label"
fast_refused "an order that is not a list" 'p["fastest"]["order"]="1,2"' '"order": [<n>, ...]'
fast_refused "a line over the width limit" 'p["fastest"]["why"]="x"*120' "wider than 100 columns"
fast_refused "a why with a newline (a second, unchecked Fastest line)" 'p["fastest"]["why"]="ok\nFastest  9 -> 8"' "control or format character"
fast_refused "a why with an escape sequence" 'p["fastest"]["why"]="\x1b]0;t\x07 ok"' "control or format character"
fast_refused "a why with a zero-width character inside the label" 'p["fastest"]["why"]="Fast\u200best: 1 -> 2"' "control or format character"
fast_refused "a string fastest with a newline" 'p["fastest"]="1 -> 2\nOptimal: X"' "control or format character"
fast_refused "a why with a line separator (U+2028)" 'p["fastest"]["why"]="ok\u2028Optimal: forged"' "control or format character"
fast_refused "a milestone title with a newline (any field, not only fastest)" 'p["milestones"][0]["title"]="t\nFastest: forged"' "control or format character"
fast_refused "an aside with an escape sequence" 'p["aside"]=["x\x1b[31mred"]' "control or format character"
fast_refused "a cost with an escape sequence" 'p["cost"]="\x1b[2J"' "control or format character"
python3 -c "import json,sys; r=json.load(open(sys.argv[1])); r[0]['item']='a\nFastest: 7'; json.dump(r, open(sys.argv[2],'w'))" "$T/rows.json" "$T/rowsnl.json"
check "fastest refuses: a row item with a newline" '! "$ANT" backlog timeline "$T/rowsnl.json" "$T/plan.json" > "$T/tln" 2>&1 && grep -q "control or format character" "$T/tln"'
fast_refused "a fullwidth label in the why" 'p["fastest"]["why"]="\uff26\uff41\uff53\uff54\uff45\uff53\uff54\uff1a 1 -> 2"' "repeats the Fastest label"
python3 -c "import json,sys; p=json.load(open(sys.argv[1])); p['fastest']['why']='x'*5000; json.dump(p, open(sys.argv[2],'w'))" "$T/plan.json" "$T/widef.json"
"$ANT" backlog timeline "$T/rows.json" "$T/widef.json" > "$T/tlw" 2>&1; rc=$?
check "timeline: the width refusal quotes a clipped line, not the whole of it" '[ $rc -eq 1 ] && grep -q "wider than 100 columns" "$T/tlw" && [ "$(wc -c < "$T/tlw")" -lt 600 ]'
python3 -c "import sys; open(sys.argv[1],'w').write('['*100000 + ']'*100000)" "$T/deep.json"
"$ANT" backlog timeline "$T/rows.json" "$T/deep.json" > "$T/tld" 2>&1; rc=$?
check "timeline: JSON nested too deep is refused with exit 1, not a traceback" '[ $rc -eq 1 ] && ! grep -q Traceback "$T/tld"'
python3 -c "import json,sys; p=json.load(open(sys.argv[1])); p['fastest']='1 -> 2, the cheap one waits'; json.dump(p, open(sys.argv[2],'w'))" "$T/plan.json" "$T/oldf.json"
"$ANT" backlog timeline "$T/rows.json" "$T/oldf.json" > "$T/tlo" 2> "$T/tlo.err"; rc=$?
check "fastest: the string form still draws for 0.13.6, with a deprecation line on stderr" \
  '[ $rc -eq 0 ] && last "$T/tlo" | grep -qxF "Fastest: 1 -> 2, the cheap one waits" && grep -q "deprecated" "$T/tlo.err" && grep -qF "\"order\"" "$T/tlo.err"'
cat > "$T/srows.json" <<'EOF'
[{"n": "1", "item": "gate on the batch", "eta": "20-40 min"}, {"n": "2", "item": "deploy", "eta": "unknown"}]
EOF
printf '{"kind":"schedule","eta":"1-2 h","milestones":[{"id":"now","title":"gate","state":"ready","items":["1"]},{"id":"then","title":"deploy","state":"wait","wait":"the gate","items":["2"]}]}' > "$T/splan.json"
"$ANT" backlog timeline "$T/srows.json" "$T/splan.json" > "$T/stl" 2>&1; rc=$?
check "schedule: no Fastest, no sizes, ETA ranges shown" '[ $rc -eq 0 ] && head -1 "$T/stl" | grep -qF "all done 1-2 h" && grep -q "gate on the batch.*20-40 min" "$T/stl" && ! grep -q Fastest "$T/stl"'
# @S-backlog-016
check "schedule: no Optimal line either" '! grep -q Optimal "$T/stl"'
sed 's/20-40 min/20 min/' "$T/srows.json" > "$T/srows2.json"
check "schedule: a single-number ETA is refused" '! "$ANT" backlog timeline "$T/srows2.json" "$T/splan.json" > "$T/stl2" 2>&1 && grep -q "not a range" "$T/stl2"'
sed 's/20-40 min/2026-12-01/' "$T/srows.json" > "$T/srows3.json"
check "schedule: a date is not a range" '! "$ANT" backlog timeline "$T/srows3.json" "$T/splan.json" > "$T/stl3" 2>&1 && grep -q "not a range" "$T/stl3"'
check "schedule: ranges with words around them are ranges; partial dates are not (review B r2)" \
  'python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import render_timeline as T; ok = [\"~20-40 min\", \"20-40 min (est.)\", \"1h30-2h\", \"about 1-2 h\", \"1-2 working days\", \"1 到 2 小時\"]; no = [\"20 min\", \"2026-12\", \"12-01\", \"3\"]; sys.exit(0 if all(map(T.is_range, ok)) and not any(map(T.is_range, no)) else 1)" "$HOME_DIR/libexec"'
check "schedule: a unit spelt out in full, or a range across units, is a range; a date with a year word is not (review B r3)" \
  'python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import render_timeline as T; ok = [\"20 minutes - 40 minutes\", \"10 minutes to 20 minutes\", \"2 sprints - 3 sprints\", \"45 min - 1 h\", \"30 seconds-1 minutes\", \"1 working day - 2 working days\"]; no = [\"20 minutes\", \"12-01\", \"2026年12-01\", \"2026-12-01 to 2026-12-05\"]; sys.exit(0 if all(map(T.is_range, ok)) and not any(map(T.is_range, no)) else 1)" "$HOME_DIR/libexec"'
printf '{"kind":"schedule","milestones":5}' > "$T/badplan.json"
printf '{"kind":"schedule","milestones":[{"id":"a","title":"t","state":"ready","items":"12"}]}' > "$T/badplan2.json"
check "timeline: milestones that are not a list, or items that are not a list, are refused with the shape" \
  '! "$ANT" backlog timeline "$T/srows.json" "$T/badplan.json" > "$T/bp1" 2>&1 && ! "$ANT" backlog timeline "$T/srows.json" "$T/badplan2.json" > "$T/bp2" 2>&1 && grep -q "a list of objects, each with a list of items" "$T/bp1" && grep -q "a list of objects, each with a list of items" "$T/bp2"'
python3 -c "import json,sys; r=json.load(open(sys.argv[1])); r.append(dict(r[0], item='a second row 1')); json.dump(r, open(sys.argv[2],'w'))" "$T/srows.json" "$T/srows4.json"
check "timeline: two rows with the same n are refused" '! "$ANT" backlog timeline "$T/srows4.json" "$T/splan.json" > "$T/stl4" 2>&1 && grep -q "row 1 is in rows.json 2 times" "$T/stl4"'
printf '["a"]' > "$T/notobj.json"
check "table and timeline: rows that are not objects are refused, not a traceback" \
  '! "$ANT" backlog table "$T/notobj.json" > "$T/no1" 2>&1 && ! "$ANT" backlog timeline "$T/notobj.json" "$T/splan.json" > "$T/no2" 2>&1 && grep -q "list of objects" "$T/no1" && grep -q "list of objects" "$T/no2" && ! grep -q Traceback "$T/no1" "$T/no2"'

# @S-backlog-012
# --no-config holds for its own call only: a lint calling main() in-process
# reads its config again afterwards (review B r8).
mkdir -p "$T/inproc/.ant" && printf 'backlog_lang=zh-TW\n' > "$T/inproc/.ant/config"
py "$T/inproc" <<'PY'
import contextlib, io, sys
sys.path.insert(0, sys.argv[1])
import _backlog_ranking as R
with contextlib.redirect_stdout(io.StringIO()):
    R.main(["--root", sys.argv[3], "--no-config", "config"])
c = R.load_config(sys.argv[3])
print("ok after main(--no-config), load_config reads the config again" if c.lang == "zh-TW"
      else "FAIL after main(--no-config), load_config still reads the defaults")
PY
# A clone the user has not trusted: its .ant/config is not read -- no
# backlog= path, no pattern, no deployed_sha_cmd= run -- and one line says how
# to trust it; trusted, the keys apply (operator 2026-12-01).
UO="$T/uo" UB="$T/ub"
mkdir -p "$UO/docs" "$UO/notes" "$UO/.ant" && (cd "$UO" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  printf -- '- `P1` **DEFAULT-ENTRY** -- the default path\n' > docs/backlog.md &&
  printf -- '- `P1` **CONFIGURED-ENTRY** -- the path backlog= names\n' > notes/other.md &&
  printf 'backlog=notes/other.md\nbacklog_lang=zh-TW\ndeployed_sha_cmd=touch %s/ran-deployed; git rev-parse HEAD\n' "$T" > .ant/config &&
  git add -A && git commit -qm uo)
git clone -q "$UO" "$UB" 2>/dev/null
git -C "$UB" config user.email t@example.invalid; git -C "$UB" config user.name t
UBR="$(cd -P "$UB" && pwd -P)"
git -C "$UB" config ant.trustedRepo "$UBR"
(cd "$UB" && "$ANT" backlog check) > "$T/u1" 2>&1; rc=$?
check "an untrusted clone: check reads no .ant/config key and runs no deployed_sha_cmd=; the default backlog is counted" \
  '[ $rc -eq 0 ] && [ ! -e "$T/ran-deployed" ] && ! grep -q "deployed_sha_cmd" <(grep -v "not trusted" "$T/u1") && last "$T/u1" | grep -qxF "ant backlog check: OK (1 open)"'
check "an untrusted clone: one line says how to trust it (a trust in the repository's own git config counts for nothing)" \
  'grep -qF "not trusted: .ant/config is not read here" "$T/u1" && grep -qF "git config --global --add ant.trustedRepo $UBR" "$T/u1"'
(cd "$UB" && "$ANT" backlog show --pri P1) > "$T/u2" 2>&1
check "an untrusted clone: show lists the default backlog's entries, not the configured file's" \
  'grep -q "DEFAULT-ENTRY" "$T/u2" && ! grep -q "CONFIGURED-ENTRY" "$T/u2" && grep -qF "not trusted" "$T/u2"'
(cd "$UB" && "$ANT" backlog config) > "$T/u3" 2>&1
check "an untrusted clone: config says .ant/config was not read, every key its default" \
  'grep -q "^  backlog=docs/backlog.md    (default)" "$T/u3" && last "$T/u3" | grep -qF ".ant/config not read"'
check "an untrusted clone: the table is drawn in the default language" \
  '(cd "$UB" && "$ANT" backlog table "$T/rows.json") > "$T/u4" 2>&1 && ! grep -q "理由" "$T/u4" && grep -q "Why" "$T/u4"'
# The citation module loads a config when imported: it must not open an
# untrusted one either -- a committed link to /dev/zero is read without end,
# a config that is not UTF-8 ends in a traceback (review B r7). Memory capped.
ln -sf /dev/zero "$UB/.ant/config"
(cd "$UB" && memcap 1000000 && timeout 30 "$ANT" backlog check) > "$T/u7" 2>&1; rc=$?
check "an untrusted clone whose .ant/config is a link to /dev/zero: check never opens it, and passes" \
  '[ $rc -eq 0 ] && last "$T/u7" | grep -qxF "ant backlog check: OK (1 open)"'
rm -f "$UB/.ant/config"; printf 'backlog_lang=\377\n' > "$UB/.ant/config"
(cd "$UB" && "$ANT" backlog check) > "$T/u8" 2>&1; rc=$?
check "an untrusted clone whose .ant/config is not UTF-8: check reads the defaults and passes" \
  '[ $rc -eq 0 ] && ! grep -q Traceback "$T/u8" && last "$T/u8" | grep -qxF "ant backlog check: OK (1 open)"'
E=$'\033'
printf -- '- `P1` **ESC-ENTRY** %s]0;owned%s\\ %s[2J\n' "$E" "$E" "$E" > "$UB/docs/backlog.md"
(cd "$UB" && "$ANT" backlog show --pri P1) > "$T/u9" 2>&1
check "an untrusted clone's backlog text reaches the terminal with no control character" \
  'grep -q "ESC-ENTRY" "$T/u9" && ! LC_ALL=C grep -q "$E" "$T/u9"'
(cd "$UB" && git checkout -q -- .ant/config docs/backlog.md)
# A FIFO at the default backlog path (a tarball's) is no backlog: never waited on (review B r9).
rm "$UB/docs/backlog.md"; mkfifo "$UB/docs/backlog.md"
(cd "$UB" && timeout 20 "$ANT" backlog check) > "$T/u13" 2>&1; rc=$?
check "an untrusted clone whose default backlog is a FIFO: check does not wait on it" '[ $rc -ne 124 ] && grep -q "SKIPPED\|not read\|no backlog" "$T/u13"'
rm "$UB/docs/backlog.md"; (cd "$UB" && git checkout -q -- docs/backlog.md)
# A sparse backlog (a tarball's: tiny on disk, huge to read) is refused by its
# size, never read whole (review B r10). Memory capped.
truncate -s 512M "$UB/docs/backlog.md"
(cd "$UB" && memcap 700000 && timeout 30 "$ANT" backlog check) > "$T/u14" 2>&1; rc=$?
check "an untrusted clone whose backlog is a sparse 512 MiB file: refused by its size, not read" '[ $rc -eq 1 ] && grep -q "over 8 MiB" "$T/u14"'
rm "$UB/docs/backlog.md"; (cd "$UB" && git checkout -q -- docs/backlog.md)
# Committed content under 8 MiB holds "what next" for no time that grows
# faster than the file (review B r11): each shape below took minutes or hours
# before. A minute of slack for a loaded host; linear, each takes seconds.
ubl() { python3 -c "$1" > "$UB/docs/backlog.md"; }
ubl 'import sys; sys.stdout.write("".join("- `P1` **e%d** -- x\n" % i for i in range(200000)))'
(cd "$UB" && timeout 60 "$ANT" backlog show) > "$T/u15" 2>&1; rc=$?
check "an untrusted clone's backlog of 200k entries: show reads each entry's body once (not quadratic)" '[ $rc -eq 1 ] || [ $rc -eq 0 ] && grep -q "200000 open" "$T/u15"'
ubl 'import sys; sys.stdout.write("- `P1` **q** -- " + "“" * 400000 + "\n")'
(cd "$UB" && timeout 60 "$ANT" backlog check) > "$T/u16" 2>&1; rc=$?
check "an untrusted clone's line of 400k opening curly quotes: the default quote pattern is linear" '[ $rc -eq 0 ] && last "$T/u16" | grep -qxF "ant backlog check: OK (1 open)"'
ubl 'import sys; sys.stdout.write("- `P1` **c** -- " + " ".join("`%07x`" % (0xf000000 + i) for i in range(60000)) + "\n")'
(cd "$UB" && timeout 60 "$ANT" backlog check) > "$T/u17" 2>&1; rc=$?
check "an untrusted clone's 60k cited ids: git resolves them in one go, not one process each" '[ $rc -eq 0 ] && grep -qF "0 dangling of 60000 candidate(s)" "$T/u17"'
ubl 'import sys; w = sys.stdout.write; w("- `P1` **d** -- " + " ".join("deployed `%07x`" % (0xe000000 + i) for i in range(400)) + "\n"); w("".join("  not deployed `%07x`\n" % (0xd000000 + i) for i in range(400)))'
(cd "$UB" && timeout 60 "$ANT" backlog check) > "$T/u18" 2>&1; rc=$?
check "an untrusted clone's 400 deploy records x 400 claims: no git process per pair" '[ $rc -eq 0 ] && grep -qF "no stale \"not deployed\" claim" "$T/u18"'
printf -- '- `P1` **bad** -- \377\n' > "$UB/docs/backlog.md"
(cd "$UB" && "$ANT" backlog check) > "$T/u19" 2>&1; rc=$?
check "an untrusted clone's backlog that is not UTF-8: check fails saying so, not with a traceback" \
  '[ $rc -eq 1 ] && ! grep -q Traceback "$T/u19" && grep -q "not UTF-8" "$T/u19"'
# Review B r12: deploy records against "not deployed" phrases on one line were
# compared each with each ...
ubl 'import sys; sys.stdout.write("- `P1` **n** -- " + "deployed `abc1234` not deployed; " * 30000 + "\n")'
(cd "$UB" && timeout 60 "$ANT" backlog check) > "$T/u20" 2>&1; rc=$?
check "an untrusted clone's line of 30k deploy records and claims: no time records x claims" \
  '[ $rc -eq 0 ] && last "$T/u20" | grep -qxF "ant backlog check: OK (1 open)"'
# ... and every cited commit asked of one git process was parsed and kept:
# 48 commits of an 8 MiB message (a pack of a few KB) need about 400 MB at
# once. Memory capped; the commits are on a side branch, so all 48 dangle.
(cd "$UB" && git checkout -q -- docs/backlog.md && git checkout -q -b big && head -c $((8 << 20)) /dev/zero | tr '\0' x > "$T/bigmsg" &&
  for _ in $(seq 48); do git commit -q --allow-empty --no-verify -F "$T/bigmsg" && git rev-parse --short=12 HEAD; done > "$T/bigc"; git checkout -q -)
{ printf -- '- `P1` **m** --'; while read -r c; do printf ' `%s`' "$c"; done < "$T/bigc"; echo; } > "$UB/docs/backlog.md"
(cd "$UB" && memcap 300000 && timeout 60 "$ANT" backlog check) > "$T/u21" 2>&1; rc=$?
check "an untrusted clone's 48 cited commits of 8 MiB each: git holds none of them at once, and all 48 are found dangling" \
  '[ $rc -eq 1 ] && grep -qF "48 dangling citation(s)" "$T/u21"'
# Real commits, so the walk runs (review B r12): 50 deploy records and 2900
# claims, none deployed -- per pair this is 145k git processes; one walk here.
python3 -c 'import sys
for i in range(1, 3001):
    sys.stdout.write("commit refs/heads/many\nmark :%d\ncommitter t <t@example.invalid> 1700000000 +0000\ndata 2\nc\n%s\n" % (i, "from :%d\n" % (i - 1) if i > 1 else ""))' |
  (cd "$UB" && git fast-import --quiet --export-marks="$T/many.marks")
python3 - "$T/many.marks" > "$UB/docs/backlog.md" <<'PY'
import sys
m = dict(l.split() for l in open(sys.argv[1]))
print("- `P1` **w** -- " + " ".join("deployed `%s`" % m[":%d" % i][:12] for i in range(1, 51)))
sys.stdout.write("".join("  not deployed `%s`\n" % m[":%d" % i][:12] for i in range(101, 3001)))
PY
(cd "$UB" && timeout 60 "$ANT" backlog check) > "$T/u22" 2>&1; rc=$?
check "an untrusted clone's 50 deploy records x 2900 claims on real commits: one walk, no stale claim, every citation judged" \
  '[ $rc -eq 1 ] && grep -qF "no stale \"not deployed\" claim" "$T/u22" && grep -qF "2950 dangling citation(s)" "$T/u22"'
(cd "$UB" && git checkout -q -- docs/backlog.md)
(cd "$UB" && git checkout -q -- docs/backlog.md)
# Each piece on its own (review B r8): run as ant backlog runs it, with
# --no-config, the counter and the module it imports open no .ant/config at
# all (an audit hook sees every open) ...
py "$UB" <<'PY'
import os, runpy, sys
os.chdir(sys.argv[3])  # where ant backlog runs it: the repository's top
seen = []
sys.addaudithook(lambda ev, args: seen.append(str(args[0])) if ev == "open" and str(args[0]).endswith(".ant/config") else None)
sys.argv = [sys.argv[1] + "/_backlog_ranking.py", "--root", sys.argv[3], "--name", "t", "--no-config", "check"]
try:
    runpy.run_path(sys.argv[0], run_name="__main__")
except SystemExit:
    pass
print("ok --no-config: the counter and the citation module open no .ant/config" if not seen
      else f"FAIL --no-config: .ant/config opened {len(seen)} time(s)")
PY
trust "$UB"
printf 'backlog_lang=\377\n' > "$UB/.ant/config"
(cd "$UB" && "$ANT" backlog check) > "$T/u10" 2>&1; rc=$?
check "a trusted repository's .ant/config that is not UTF-8 fails naming it, not with a traceback" \
  '[ $rc -eq 2 ] && ! grep -q Traceback "$T/u10" && grep -q "not UTF-8" "$T/u10"'
(cd "$UB" && git checkout -q -- .ant/config)
# ... and where it is read, a link to /dev/zero is never read: it stops the command (S-antchup-013).
ln -sf /dev/zero "$UB/.ant/config"
(cd "$UB" && memcap 1000000 && timeout 30 "$ANT" backlog check) > "$T/u12" 2>&1; rc=$?
check "a trusted .ant/config that is a link to /dev/zero stops check, naming the fix (S-antchup-013); never read" \
  '[ $rc -eq 2 ] && grep -q "^ant: .ant/config is not read: it is a link -- replace the link with the file" "$T/u12"'
rm -f "$UB/.ant/config"; (cd "$UB" && git checkout -q -- .ant/config)
# A config is read whole up to 1 MiB; a longer one is refused as such, never
# as "not UTF-8" because the cut split a character (review B r8).
{ cat "$UB/.ant/config"; python3 -c 'import sys; sys.stdout.write("# " + "é" * 600000 + "\n")'; } > "$T/bigconf"; cp "$T/bigconf" "$UB/.ant/config"
(cd "$UB" && "$ANT" backlog check) > "$T/u11" 2>&1; rc=$?
check "a trusted .ant/config over 1 MiB fails saying so, not as \"not UTF-8\"" \
  '[ $rc -eq 2 ] && grep -q "over 1 MiB" "$T/u11" && ! grep -q "not UTF-8" "$T/u11"'
(cd "$UB" && git checkout -q -- .ant/config)
(cd "$UB" && "$ANT" backlog check) > "$T/u5" 2>&1; (cd "$UB" && "$ANT" backlog show) > "$T/u6" 2>&1
check "trusted in the user's global git config: the keys apply and deployed_sha_cmd= runs" \
  '[ -e "$T/ran-deployed" ] && grep -q "the deployed commit: .* from deployed_sha_cmd=" "$T/u5" && grep -q "notes/other.md: 1 open" "$T/u6" && ! grep -qF "not trusted" "$T/u5" "$T/u6"'

# @N-backlog-001
snap() { find . -path ./.git -prune -o -type f -print | sort | xargs cksum; }
git add -A >/dev/null 2>&1; git commit -qm four
before="$(snap)"; st0="$(git status --porcelain)"
for sub in "" "show --pri P2" "check" "config" "table $T/rows.json" "timeline $T/rows.json $T/plan.json"; do
  # shellcheck disable=SC2086 # the subcommand and its words
  "$ANT" backlog $sub > /dev/null 2>&1
done
check "no subcommand writes a file in the repo" '[ "$(snap)" = "$before" ] && [ "$(git status --porcelain)" = "$st0" ]'

# @S-backlog-011
V="$T/v"; mkdir -p "$V/docs"; cd "$V" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
trust "$V"
cp "$R/$B" docs/backlog.md
"$ANT" init > /dev/null 2>&1
check "init vendors the counter and the citation check" 'cmp -s scripts/_backlog_ranking.py "$KIT/_backlog_ranking.py" && cmp -s scripts/_backlog_dangling_shas.py "$KIT/_backlog_dangling_shas.py" && [ -x scripts/_backlog_ranking.py ]'
git add -A && git commit -q --no-verify -m v
"$ANT" backlog check > "$T/v1" 2>&1; r1=$?
python3 scripts/_backlog_ranking.py check > "$T/v2" 2>&1; r2=$?
check "the vendored counter runs without the plugin, with ant backlog check's verdict" \
  '[ "$r1" = "$r2" ] && [ "$(last "$T/v1" | sed "s/^ant backlog check://")" = "$(last "$T/v2" | sed "s/^backlog://")" ] || { tail -2 "$T/v1" "$T/v2"; false; }'
python3 scripts/_backlog_dangling_shas.py > "$T/v3" 2>&1
check "the vendored citation check runs on its own" 'last "$T/v3" | grep -q "^backlog citations: \(OK\|FAILED\)"'
mkdir -p "$T/nu/docs" && (cd "$T/nu" && git init -q . && printf -- '- `P1` **x** -- \377\n' > docs/backlog.md)
(cd "$T/nu" && python3 "$KIT/_backlog_dangling_shas.py") > "$T/v4" 2>&1; rc=$?
check "the citation check run by itself: a backlog that is not UTF-8 fails saying so, not with a traceback (review B r12)" \
  '[ $rc -eq 1 ] && ! grep -q Traceback "$T/v4" && last "$T/v4" | grep -q "^backlog citations: FAILED"'
echo '# local edit' >> scripts/_backlog_ranking.py
check "doctor reports a drifted counter" '! "$ANT" doctor > "$T/v4" 2>&1 && grep -qF "drift: scripts/_backlog_ranking.py differs from the kit" "$T/v4"'

# @S-backlog-017
PL="$T/pl"; mkdir -p "$PL/docs"; cd "$PL" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
trust "$PL"
cat > docs/backlog.md <<'PLANS'
# Backlog

## Plans

- plan `onprem` rank 2 -- docs/plans/onprem.md
- plan `billing` rank 1 -- docs/plans/billing.md

## Items

- `P1` **refund floor** `plan:billing` -- no floor (退款)
- `P2` **two plans** `plan:billing,onprem` -- shared
- `P2` **untagged** -- in default
- `P3` (fixed) **closed one** `plan:ghost` -- history, not judged
PLANS
git add -A && git commit -q --no-verify -m pl
"$ANT" backlog show > "$T/pl1" 2>&1; rc=$?
lno() { grep -n "$1" "$2" | sed -n 1p | cut -d: -f1; }
check "plans: show lists each declared plan in rank order with its counts and file, default last" \
  '[ $rc -eq 0 ] && grep -qE "^    #1 billing: 2 open \(P0 0 / P1 1 / P2 1 / P3 0 / P4 0\) -- docs/plans/billing.md" "$T/pl1" && grep -qE "^    #2 onprem: 1 open .* -- docs/plans/onprem.md" "$T/pl1" && grep -qE "^    default: 1 open \(P0 0 / P1 0 / P2 1 / P3 0 / P4 0\)" "$T/pl1" && [ "$(lno "#1 billing" "$T/pl1")" -lt "$(lno "#2 onprem" "$T/pl1")" ] && [ "$(lno "#2 onprem" "$T/pl1")" -lt "$(lno "    default:" "$T/pl1")" ] || { cat "$T/pl1"; false; }'
"$ANT" backlog check > "$T/pl2" 2>&1; rc=$?
check "plans: check passes a backlog whose tags all name declared plans" \
  '[ $rc -eq 0 ] && grep -qE "plans: 2 declared" "$T/pl2" || { cat "$T/pl2"; false; }'
cat >> docs/backlog.md <<'PLANS'
- `P2` **stray tag** `plan:ghost` -- names no plan
- plan `billing` rank 3 -- docs/plans/again.md
- plan `infra` rank 2 -- /etc/passwd
- plan `up` rank 4 -- ../outside.md
PLANS
git add -A && git commit -q --no-verify -m pl2
"$ANT" backlog show > "$T/pl3" 2>&1; rc=$?
check "plans: an undeclared tag, a plan declared twice, a shared rank and an absolute or climbing file are drift, naming the line" \
  '[ $rc -eq 1 ] && grep -qF "DRIFT: L14: plan ghost is not declared" "$T/pl3" && grep -qF "DRIFT: L15: plan billing is declared twice (first on L6)" "$T/pl3" && grep -qF "DRIFT: L16: plans onprem and infra share rank 2" "$T/pl3" && grep -qF "DRIFT: L16: plan infra names the file /etc/passwd" "$T/pl3" && grep -qF "DRIFT: L17: plan up names the file ../outside.md" "$T/pl3" && ! grep -q "L13: plan ghost" "$T/pl3" && last "$T/pl3" | grep -q "drift(s) -- report them before ranking" || { cat "$T/pl3"; false; }'
"$ANT" backlog check > "$T/pl4" 2>&1; rc=$?
check "plans: check fails on the same drift" '[ $rc -eq 1 ] && grep -qF "plan ghost is not declared" "$T/pl4" && last "$T/pl4" | grep -q "FAILED" || { tail -3 "$T/pl4"; false; }'
check "plans: the plan file is named, never opened" '! grep -q "root:" "$T/pl3" "$T/pl4"'
# @S-backlog-018
git show HEAD~1:docs/backlog.md > "$T/pl-clean.md" && cp "$T/pl-clean.md" docs/backlog.md && git add -A && git commit -q --no-verify -m pl3
"$ANT" backlog show --plans > "$T/pj" 2>&1; rc=$?
check "plans --plans: one PLAN line of ASCII JSON per plan, rank order, default last, nothing else before the verdict" \
  '[ $rc -eq 0 ] && [ "$(grep -c "^PLAN {" "$T/pj")" -eq 3 ] && [ "$(grep -vc "^PLAN {" "$T/pj")" -eq 1 ] && last "$T/pj" | grep -q "^ant backlog: " && ! LC_ALL=C grep -q "[^ -~]" <(grep "^PLAN" "$T/pj") || { cat "$T/pj"; false; }'
check "plans --plans: name, rank, state, open, done, next and file per plan" \
  'grep "^PLAN" "$T/pj" | sed "s/^PLAN //" | python3 -c "
import json,sys
r=[json.loads(l) for l in sys.stdin]
assert [p[\"name\"] for p in r]==[\"billing\",\"onprem\",\"default\"], r
b,o,d=r
assert (b[\"rank\"],b[\"state\"],b[\"open\"],b[\"done\"],b[\"file\"])==(1,\"open\",2,0,\"docs/plans/billing.md\"), b
assert b[\"next\"][\"line\"]==10 and b[\"next\"][\"pri\"]==\"P1\" and \"refund floor\" in b[\"next\"][\"text\"], b
assert (o[\"open\"],o[\"next\"][\"line\"])==(1,11), o
assert (d[\"rank\"],d[\"open\"],d[\"done\"],d[\"file\"])==(None,1,0,\"\"), d
"'
printf -- '- `P3` (fixed) **billing done** `plan:billing` -- landed\n- `P2` (fixed) **onprem done** `plan:onprem` -- landed\n' >> docs/backlog.md
sed -i 's/^- `P2` \*\*two plans\*\* `plan:billing,onprem`.*$/- `P2` (fixed) **two plans** `plan:billing,onprem` -- shared/' docs/backlog.md
git add -A && git commit -q --no-verify -m pl4
"$ANT" backlog show --plans > "$T/pj2" 2>&1
check "plans --plans: done counts closed tagged entries; a plan with nothing open is clear, next null" \
  'grep "^PLAN" "$T/pj2" | sed "s/^PLAN //" | python3 -c "
import json,sys
r={p[\"name\"]:p for p in map(json.loads, sys.stdin)}
assert (r[\"billing\"][\"open\"],r[\"billing\"][\"done\"])==(1,2), r
assert (r[\"onprem\"][\"state\"],r[\"onprem\"][\"open\"],r[\"onprem\"][\"done\"],r[\"onprem\"][\"next\"])==(\"clear\",0,2,None), r
"'
# @S-backlog-023
# md_same <md> <show> <plans>: the table's rows equal show --plans (order, rank,
# open, done) and show's own lines (#<rank> <name>: <n> open, DONE since), the
# status cell empty, every row exactly 5 cells split on unescaped pipes.
md_same() {
  python3 - "$1" "$2" "$3" <<'PY'
import json, re, sys
md, show, pl = (open(f, encoding="utf-8").read().split("\n") for f in sys.argv[1:])
def split(l):
    out, cur, i = [], "", 0
    while i < len(l):
        ch = l[i]
        if ch == "\\" and i + 1 < len(l):
            cur += l[i:i + 2]; i += 2; continue
        if ch == "|":
            out.append(cur); cur = ""
        else:
            cur += ch
        i += 1
    out.append(cur)
    return [c.strip() for c in out[1:-1]]
rows = [split(l) for l in md if l.startswith("|")][2:]
assert all(len(r) == 5 for r in rows), rows
plans = [json.loads(l[5:]) for l in pl if l.startswith("PLAN ")]
assert [r[1] for r in rows] == [p["display"] for p in plans], (rows, plans)
op = {m.group(2): int(m.group(3)) for l in show for m in [re.match(r"^    (#\d+ )?(\S+): (\d+) open", l)] if m}
dl = [l for l in show if l.startswith("  DONE since ")]
dn = {} if not dl or dl[0].endswith(": none") else {k: int(v) for k, v in (x.rsplit(" ", 1) for x in dl[0].split(": ", 1)[1].split(", "))}
for r, p in zip(rows, plans):
    want = [str(p["rank"]) if p["rank"] is not None else "-", p["display"], str(p["open"]), str(p["done"]), ""]
    assert r == want, (r, want)
    assert op[p["display"]] == p["open"] and dn.get(p["name"], 0) == p["done"], (p, op, dn)
print("same")
PY
}
"$ANT" backlog show --plans-md > "$T/pm" 2>&1; rc=$?
"$ANT" backlog show > "$T/pm-show" 2>&1
check "plans-md: a header, a delimiter, one row per declared plan + default, nothing else before the verdict" \
  '[ $rc -eq 0 ] && [ "$(grep -c "^|" "$T/pm")" -eq 5 ] && [ "$(grep -vc "^|" "$T/pm")" -eq 1 ] && grep -qxF "| # | plan | open | done today | status |" <<<"$(sed -n 1p "$T/pm")" && grep -qE "^\|(-+|:?-+:?)(\|:?-+:?)+\|$" <<<"$(sed -n 2p "$T/pm")" && grep -q "^ant backlog: " <<<"$(last "$T/pm")" || { cat "$T/pm"; false; }'
check "plans-md: #, plan, open and done equal show --plans and show; the status cell is empty" \
  'grep -qx same <<<"$(md_same "$T/pm" "$T/pm-show" "$T/pj2")" || { md_same "$T/pm" "$T/pm-show" "$T/pj2"; cat "$T/pm"; false; }'
"$ANT" backlog show --plans-md --lang zh-TW > "$T/pm-tw" 2>&1
check "plans-md: --lang zh-TW labels the header in zh-TW, the rows unchanged" \
  'grep -qxF "| # | 計畫 | 未完成 | 今天完成 | 現況 |" <<<"$(sed -n 1p "$T/pm-tw")" && cmp -s <(sed -n "3,5p" "$T/pm") <(sed -n "3,5p" "$T/pm-tw") || { cat "$T/pm-tw"; false; }'
mkdir -p .ant && printf 'backlog_lang=zh-CN\n' > .ant/config
"$ANT" backlog show --plans-md > "$T/pm-cn" 2>&1
rm -f .ant/config
check "plans-md: backlog_lang= sets the header language when no --lang" \
  'grep -qxF "| # | 计划 | 未完成 | 今天完成 | 现况 |" <<<"$(sed -n 1p "$T/pm-cn")" || { cat "$T/pm-cn"; false; }'
"$ANT" backlog show --plans-md --since 2020-01-01 > "$T/pm-since" 2>&1
check "plans-md: --since names its window in the done header, never today" \
  'grep -qxF "| # | plan | open | done since 2020-01-01 00:00 | status |" <<<"$(sed -n 1p "$T/pm-since")" || { cat "$T/pm-since"; false; }'
cd "$R" || exit 2
"$ANT" backlog show > "$T/pl5" 2>&1
check "plans: a backlog with no declaration and no tag puts every open entry in default, no drift" \
  'grep -qE "^  PLANS: none declared -- every open entry is in default" "$T/pl5" && ! grep -q "DRIFT: .*plan" "$T/pl5" || { cat "$T/pl5"; false; }'
"$ANT" backlog show --plans-md > "$T/pm-none" 2>&1; rc=$?
check "plans-md: no plan declared prints a one-line notice instead of an empty table, then the verdict" \
  '! grep -q "^|" "$T/pm-none" && [ "$(wc -l < "$T/pm-none")" -eq 2 ] && grep -qxE "PLANS: none declared -- every open entry is in default \([0-9]+ open, [0-9]+ done\); no table" "$T/pm-none" && last "$T/pm-none" | grep -q "^ant backlog: " || { cat "$T/pm-none"; false; }'
mkdir -p "$T/pk/.ant" "$T/pk/docs" && cp "$PL/docs/backlog.md" "$T/pk/docs/" && (cd "$T/pk" && git init -q . && git add -A) && trust "$T/pk"
printf 'backlog_plan_re=`plan:[a-z]+`\n' > "$T/pk/.ant/config"
(cd "$T/pk" && "$ANT" backlog show) > "$T/pl6" 2>&1; rc=$?
check "plans: a backlog_plan_re= without a group fails with exit 2 naming the key" '[ $rc -eq 2 ] && grep -qF "backlog_plan_re=" "$T/pl6" || { cat "$T/pl6"; false; }'
printf 'backlog_plan_decl_re=^- plan (\\S+)\n' > "$T/pk/.ant/config"
(cd "$T/pk" && "$ANT" backlog show) > "$T/pl7" 2>&1; rc=$?
check "plans: a backlog_plan_decl_re= without the groups name and rank fails with exit 2 naming the key" '[ $rc -eq 2 ] && grep -qF "backlog_plan_decl_re=" "$T/pl7" || { cat "$T/pl7"; false; }'
printf 'backlog_plan_decl_re=^- plan `(?P<name>[^`]+)` rank (?P<rank>[0-9]+)\n' > "$T/pk/.ant/config"
printf -- '- plan `a|b\\c` rank 7\n' >> "$T/pk/docs/backlog.md"
(cd "$T/pk" && "$ANT" backlog show --plans-md) > "$T/pm-pipe" 2>&1
check "plans-md: a pipe or backslash in a cell is escaped, so every row keeps its five cells" \
  'grep -qxF "| 7 | a\\|b\\\\c | 0 | 0 |  |" "$T/pm-pipe" && python3 -c "
import re,sys
rows=[l for l in open(sys.argv[1],encoding=\"utf-8\").read().split(\"\n\") if l.startswith(\"|\")]
assert rows and all(len(re.findall(r\"(?<!\\\\)(?:\\\\\\\\)*\\|\", l))==6 for l in rows), rows
" "$T/pm-pipe" || { cat "$T/pm-pipe"; false; }'

# @S-backlog-019
TK="$T/tk"; mkdir -p "$TK/docs"; cd "$TK" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
trust "$TK"
mkdir -p .ant/work && echo '*' > .ant/work/.gitignore  # as ant init leaves it (S-runtime-dirs-001)
cat > docs/backlog.md <<'TASKS'
# Backlog

- plan `onprem` rank 2 -- docs/plans/onprem.md
- plan `billing` rank 1 -- docs/plans/billing.md
- plan `docs` rank 3

- `P2` **two plans** `plan:billing,onprem` -- shared
- `P1` **refund floor** `plan:billing` -- no floor (退款)
- `P2` (fixed) **old** `plan:docs` -- landed
TASKS
git add -A && git commit -q --no-verify -m tk
"$ANT" backlog tasks > "$T/tk1" 2>&1; rc=$?
# The expected set, written out; its digest computed here, not by the counter.
cat > "$T/tk-want" <<'WANT'
TASK {"plan":"billing","subject":"1. billing: 2 open / 0 done","status":"in_progress","description":"**refund floor** -- no floor (\u9000\u6b3e)"}
TASK {"plan":"onprem","subject":"2. onprem: 1 open / 0 done","status":"pending","description":"**two plans** -- shared"}
TASK {"plan":"docs","subject":"3. docs: 0 open / 1 done","status":"completed","description":"nothing open"}
WANT
dg() { python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest()[:16])' "$1"; }
D1="$(dg "$T/tk-want")"
check "tasks: one TASK line per plan, exact subject, status and description, an empty default left out" \
  '[ $rc -eq 0 ] && diff <(grep "^TASK " "$T/tk1") "$T/tk-want" || { cat "$T/tk1"; false; }'
check "tasks: DIGEST of the TASK lines, then the verdict naming it, nothing else" \
  '[ "$(grep -vc "^TASK " "$T/tk1")" -eq 2 ] && [ "$(sed -n 4p "$T/tk1")" = "DIGEST $D1" ] && case "$(last "$T/tk1")" in "ant backlog tasks: 3 task(s), 2 open, digest $D1; done since "*) : ;; *) false ;; esac || { cat "$T/tk1"; false; }'
"$ANT" backlog tasks > "$T/tk2" 2>&1
check "tasks: the same backlog gives the same digest" 'cmp -s "$T/tk1" "$T/tk2"'
sed -i 's/^- `P1` \*\*refund floor\*\*/- `P1` (fixed) **refund floor**/' docs/backlog.md
printf -- '- `P2` **untagged** -- in default\n' >> docs/backlog.md
git add -A && git commit -q --no-verify -m tk2
"$ANT" backlog tasks > "$T/tk3" 2>&1; rc=$?
cat > "$T/tk-want3" <<'WANT'
TASK {"plan":"billing","subject":"1. billing: 1 open / 1 done","status":"in_progress","description":"**two plans** -- shared"}
TASK {"plan":"onprem","subject":"2. onprem: 1 open / 0 done","status":"pending","description":"**two plans** -- shared"}
TASK {"plan":"docs","subject":"3. docs: 0 open / 1 done","status":"completed","description":"nothing open"}
TASK {"plan":"default","subject":"default: 1 open / 0 done","status":"pending","description":"**untagged** -- in default"}
WANT
check "tasks: closing an entry changes the set and the digest; an undeclared default with entries is last" \
  '[ $rc -eq 0 ] && diff <(grep "^TASK " "$T/tk3") "$T/tk-want3" && [ "$(sed -n 5p "$T/tk3")" = "DIGEST $(dg "$T/tk-want3")" ] && [ "$(dg "$T/tk-want3")" != "$D1" ] || { cat "$T/tk3"; false; }'
sed -i 's/^- `P2` \*\*two plans\*\* `plan:billing,onprem`/- `P2` (fixed) **two plans** `plan:billing,onprem`/' docs/backlog.md
git add -A && git commit -q --no-verify -m tk3
"$ANT" backlog tasks > "$T/tk4" 2>&1
check "tasks: no judgement in status -- clear plans completed, the first open one in_progress even when unranked" \
  'grep -qxF "TASK {\"plan\":\"billing\",\"subject\":\"1. billing: 0 open / 2 done\",\"status\":\"completed\",\"description\":\"nothing open\"}" "$T/tk4" && grep -qxF "TASK {\"plan\":\"default\",\"subject\":\"default: 1 open / 0 done\",\"status\":\"in_progress\",\"description\":\"**untagged** -- in default\"}" "$T/tk4" && [ "$(grep -c "\"status\":\"in_progress\"" "$T/tk4")" -eq 1 ] || { cat "$T/tk4"; false; }'
printf -- '- `P2` **stray** `plan:ghost` -- no plan\n' >> docs/backlog.md
git add -A && git commit -q --no-verify -m tk4
"$ANT" backlog tasks > "$T/tk5" 2>&1; rc=$?
check "tasks: drift still ends it with exit 1" '[ $rc -eq 1 ] && grep -q "^DIGEST " "$T/tk5" || { cat "$T/tk5"; false; }'
git reset -q --hard HEAD~1

# @S-backlog-020
REC="$TK/.ant/work/logs/ant/tasks-mirror"
D4="$("$ANT" backlog tasks | sed -n "s/^DIGEST //p")"
"$ANT" backlog tasks --applied "$D4" > "$T/ta1" 2>&1; rc=$?
check "tasks --applied: the current digest is recorded, one line, in the ignored local record" \
  '[ $rc -eq 0 ] && [ "$(cat "$REC")" = "$D4" ] && [ "$(wc -l < "$REC")" -eq 1 ] && [ "$(last "$T/ta1")" = "ant backlog tasks: applied $D4" ] && [ -z "$(git status --porcelain)" ] || { cat "$T/ta1"; false; }'
"$ANT" backlog tasks --applied 0123456789abcdef > "$T/ta2" 2>&1; rc=$?
check "tasks --applied: another digest is refused, naming the current one, nothing written" \
  '[ $rc -eq 1 ] && grep -qF "$D4" "$T/ta2" && [ "$(cat "$REC")" = "$D4" ] || { cat "$T/ta2"; false; }'
"$ANT" backlog tasks --applied XYZ > "$T/ta3" 2>&1; rc=$?
check "tasks --applied: a value that is not 16 lower-case hex is a usage error" '[ $rc -eq 2 ] && [ "$(cat "$REC")" = "$D4" ] || { cat "$T/ta3"; false; }'
rm -f "$REC" && echo keep > "$T/victim" && ln -s "$T/victim" "$REC"
"$ANT" backlog tasks --applied "$D4" > "$T/ta4" 2>&1; rc=$?
check "tasks --applied: never writes through a link" '[ $rc -eq 1 ] && [ "$(cat "$T/victim")" = keep ] && [ -L "$REC" ] || { cat "$T/ta4"; false; }'
rm -f "$REC"
UT="$T/tku"; mkdir -p "$UT/docs" && cp "$TK/docs/backlog.md" "$UT/docs/" && (cd "$UT" && git init -q . && git add -A && git -c user.email=t@example.invalid -c user.name=t commit -q --no-verify -m u)
UD="$(cd "$UT" && "$ANT" backlog tasks | sed -n "s/^DIGEST //p")"
(cd "$UT" && "$ANT" backlog tasks --applied "$UD") > "$T/ta5" 2>&1; rc=$?
check "tasks --applied: in a repository not trusted nothing is written, saying ant status would not read it" \
  '[ -n "$UD" ] && [ $rc -eq 1 ] && grep -qF "ant status" "$T/ta5" && [ ! -e "$UT/.ant/work/logs/ant/tasks-mirror" ] || { cat "$T/ta5"; false; }'
# @S-backlog-022
# Fixture: plans a (rank 1) and b (rank 2); history in 2020 and today.
DC="$T/dc"; mkdir -p "$DC/docs"; cd "$DC" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
trust "$DC"
dc_commit() {  # <date or "now"> <message>
  if [ "$1" = now ]; then git add -A && git commit -q --no-verify -m "$2"
  else git add -A && GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q --no-verify -m "$2"; fi
}
cat > docs/backlog.md <<'DC1'
# Backlog

- plan `a` rank 1
- plan `b` rank 2

- `P1` **alpha** `plan:a` -- lands today, deleted
- `P1` **beta** `plan:a` -- marked in place today
- `P2` **gamma** `plan:b` -- deleted, then added again reworded
- `P2` **delta** `plan:a` -- moves to plan b
- `P3` **old** `plan:b` -- deleted in 2020
- `P2` **twice** `plan:b` -- deleted, re-added, deleted again
- `P3` **untagged** -- in default, deleted today
- `P4` **stays** `plan:b` -- open
DC1
dc_commit 2020-01-01T10:00:00+00:00 c1
sed -i '/\*\*old\*\*/d' docs/backlog.md; dc_commit 2020-01-02T10:00:00+00:00 c2
sed -i -e '/\*\*alpha\*\*/d' -e 's/^- `P1` \*\*beta\*\*/- `P1` (done) **beta**/' -e '/\*\*gamma\*\*/d' \
  -e 's/^- `P2` \*\*delta\*\* `plan:a`/- `P2` **delta** `plan:b`/' -e '/\*\*twice\*\*/d' -e '/\*\*untagged\*\*/d' docs/backlog.md
dc_commit now c3
printf -- '- `P2` **twice** `plan:b` -- back\n- `P2` **gamma** `plan:b` -- reworded, same title\n' >> docs/backlog.md; dc_commit now c4
sed -i '/\*\*twice\*\*/d' docs/backlog.md; dc_commit now c5
"$ANT" backlog tasks > "$T/dc1" 2>&1; rc=$?
check "done: delete-on-done counts, a mark in place counts once, a rewrite and a move do not, one deleted twice counts once" \
  '[ $rc -eq 0 ] && grep -qF "\"subject\":\"1. a: 0 open / 2 done\"" "$T/dc1" && grep -qF "\"subject\":\"2. b: 3 open / 1 done\"" "$T/dc1" && grep -qF "\"subject\":\"default: 0 open / 1 done\"" "$T/dc1" || { cat "$T/dc1"; false; }'
check "done: the tasks verdict names the window, today since 00:00 in the local timezone" \
  'last "$T/dc1" | grep -qE "; done since $(date +%Y-%m-%d) 00:00 [+-][0-9]{4}$" || { cat "$T/dc1"; false; }'
"$ANT" backlog tasks --since 2020-01-01 > "$T/dc2" 2>&1; rc=$?
check "done: --since a date widens the window to the 2020 deletion" \
  '[ $rc -eq 0 ] && grep -qF "\"subject\":\"2. b: 3 open / 2 done\"" "$T/dc2" && last "$T/dc2" | grep -qF "; done since 2020-01-01 00:00" || { cat "$T/dc2"; false; }'
check "done: the window never changes the digest" \
  '[ "$(grep "^DIGEST " "$T/dc1")" = "$(grep "^DIGEST " "$T/dc2")" ] && ! cmp -s <(grep "^TASK " "$T/dc1") <(grep "^TASK " "$T/dc2")'
"$ANT" backlog tasks --since 2h > "$T/dc3" 2>&1; rc=$?
check "done: --since <n>h counts today's commits, not 2020's" \
  '[ $rc -eq 0 ] && grep -qF "\"subject\":\"2. b: 3 open / 1 done\"" "$T/dc3" || { cat "$T/dc3"; false; }'
"$ANT" backlog show --plans > "$T/dc4" 2>&1; rc=$?
check "done: show --plans carries the same done, verdict names the window" \
  '[ $rc -eq 0 ] && grep -q "^PLAN {\"name\":\"a\",.*\"done\":2," "$T/dc4" && last "$T/dc4" | grep -qF "; done since " || { cat "$T/dc4"; false; }'
"$ANT" backlog show > "$T/dc5" 2>&1; rc=$?
check "done: show prints one DONE line per window" \
  '[ $rc -eq 0 ] && grep -qE "^  DONE since $(date +%Y-%m-%d) 00:00 [+-][0-9]{4}: a 2, b 1, default 1$" "$T/dc5" || { cat "$T/dc5"; false; }'
"$ANT" backlog show --plans-md > "$T/dc-md" 2>&1; rc=$?
check "plans-md: done counts git history's deletions too, equal to show's DONE line and show --plans" \
  '[ $rc -eq 0 ] && grep -qx same <<<"$(md_same "$T/dc-md" "$T/dc5" "$T/dc4")" || { md_same "$T/dc-md" "$T/dc5" "$T/dc4"; cat "$T/dc-md"; false; }'
"$ANT" backlog tasks --since yesterday > "$T/dc6" 2>&1; rc=$?
check "done: a --since that is no date and no <n>h is a usage error" '[ $rc -eq 2 ] || { cat "$T/dc6"; false; }'
# The window's day is the local timezone's: 23:30 UTC on 06-01 is 06-02 in Taipei.
sed -i '/\*\*stays\*\*/d' docs/backlog.md; dc_commit 2021-06-01T23:30:00+00:00 c6
TZ=Asia/Taipei "$ANT" backlog tasks --since 2021-06-02 > "$T/dc7" 2>&1
TZ=UTC "$ANT" backlog tasks --since 2021-06-02 > "$T/dc8" 2>&1
check "done: a --since date starts at 00:00 in the local timezone (TZ)" \
  'grep -qF "\"subject\":\"2. b: 2 open / 2 done\"" "$T/dc7" && grep -qF "\"subject\":\"2. b: 2 open / 1 done\"" "$T/dc8" || { cat "$T/dc7" "$T/dc8"; false; }'
# A shallow clone and a tree with no git degrade to the in-place count, and say so.
git clone -q --depth 1 "file://$DC" "$T/dcs" 2>/dev/null && trust "$T/dcs"
(cd "$T/dcs" && "$ANT" backlog tasks) > "$T/dc9" 2>&1; rc=$?
check "done: a shallow clone counts in place only and says why, exit 0" \
  '[ $rc -eq 0 ] && grep -qF "\"subject\":\"1. a: 0 open / 1 done\"" "$T/dc9" && last "$T/dc9" | grep -qF "; done in place only -- shallow clone" || { cat "$T/dc9"; false; }'
(cd "$T/dcs" && "$ANT" backlog show) > "$T/dc10" 2>&1; rc=$?
check "done: show on a shallow clone prints the in-place line" \
  '[ $rc -eq 0 ] && grep -qF "  DONE: closed in place only -- shallow clone" "$T/dc10" || { cat "$T/dc10"; false; }'
mkdir -p "$T/dcn/docs" && cp "$DC/docs/backlog.md" "$T/dcn/docs/"
# No git at all: only the kit's counter runs there (ant needs a repository).
(cd "$T/dcn" && GIT_CEILING_DIRECTORIES="$T" python3 "$KIT/_backlog_ranking.py" --root "$T/dcn" facts --tasks) > "$T/dc11" 2>&1; rc=$?
check "done: no git history at all counts in place only, never a traceback" \
  '[ $rc -eq 0 ] && ! grep -q Traceback "$T/dc11" && grep -qF "\"subject\":\"1. a: 0 open / 1 done\"" "$T/dc11" && last "$T/dc11" | grep -qF "; done in place only -- no git history" || { cat "$T/dc11"; false; }'
# A repository with no commit yet: git log fails, the count degrades.
(cd "$T/dcn" && git init -q . && trust "$T/dcn" && "$ANT" backlog tasks) > "$T/dc12" 2>&1; rc=$?
check "done: a repository with no commit counts in place only and says git failed" \
  '[ $rc -eq 0 ] && grep -qF "\"subject\":\"1. a: 0 open / 1 done\"" "$T/dc12" && last "$T/dc12" | grep -qF "; done in place only -- git log failed" || { cat "$T/dc12"; false; }'
# @S-backlog-024
LP="$T/lp"; mkdir -p "$LP/docs"; cd "$LP" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
trust "$LP"
cat > docs/backlog.md <<'LOWS'
# Backlog

- plan `real` rank 1
- plan `adv` rank 2 -- docs/plans/adv.md
- plan `bill` rank 3
- plan `gate` rank 4
- plan `trust` rank 5
- plan `mixed` rank 6
- plan `cite` rank 7

- `P1` **refund floor** `plan:real` -- real work
- `P1` **advlow 審查 LOW** `plan:adv` -- leftovers of the review
- `P2` **adv review LOW r2** `plan:adv` -- more leftovers
- `P3` **format only backend** `plan:bill` -- low priority
- `P1` **vendor fix** `plan:gate` -- ⏰ not before 2099-01-01
- `P1` **authz 審查 LOW** `plan:trust` -- crosses the trust boundary
- `P3` **small one** `plan:mixed` -- low
- `P2` **mixed real** `plan:mixed` -- real
- `P2` **importer bug** `plan:cite` -- found in the 審查 LOW of r1, a real bug
- `P4` **untagged low** -- in default
LOWS
git add -A && git commit -q --no-verify -m lp
"$ANT" backlog show --plans > "$T/lp1" 2>&1; rc=$?
check "low: --plans gives low and display per plan: a review LOW title, P3/P4 and a time gate are not real work; a trust mention, a mixed plan and a LOW cited in a body are" \
  '[ $rc -eq 0 ] && grep "^PLAN" "$T/lp1" | sed "s/^PLAN //" | python3 -c "
import json,sys
r=[json.loads(l) for l in sys.stdin]
got=[(p[\"name\"],p[\"rank\"],p[\"low\"],p[\"display\"]) for p in r]
want=[(\"real\",1,False,\"real\"),(\"adv\",2,True,\"adv_low\"),(\"bill\",3,True,\"bill_low\"),(\"gate\",4,True,\"gate_low\"),(\"trust\",5,False,\"trust\"),(\"mixed\",6,False,\"mixed\"),(\"cite\",7,False,\"cite\"),(\"default\",None,True,\"default_low\")]
assert got==want, got
assert r[1][\"file\"]==\"docs/plans/adv.md\" and r[1][\"open\"]==2, r[1]
" || { cat "$T/lp1"; false; }'
"$ANT" backlog show > "$T/lp2" 2>&1; rc=$?
check "low: show lists a LOW-only plan by its display name and names them on one LOW-ONLY line" \
  '[ $rc -eq 0 ] && grep -qE "^    #2 adv_low: 2 open .* -- docs/plans/adv.md" "$T/lp2" && grep -qE "^    #1 real: 1 open" "$T/lp2" && grep -qE "^    default_low: 1 open" "$T/lp2" && grep -qE "^  LOW-ONLY: adv_low, bill_low, gate_low, default_low -- " "$T/lp2" || { cat "$T/lp2"; false; }'
"$ANT" backlog show --plans-md > "$T/lp3" 2>&1; rc=$?
check "low: --plans-md names a LOW-only plan by its display name, rank unchanged" \
  '[ $rc -eq 0 ] && grep -qxF "| 2 | adv_low | 2 | 0 |  |" "$T/lp3" && grep -qxF "| - | default_low | 1 | 0 |  |" "$T/lp3" && grep -qx same <<<"$(md_same "$T/lp3" "$T/lp2" "$T/lp1")" || { cat "$T/lp3"; false; }'
"$ANT" backlog tasks > "$T/lp4" 2>&1; rc=$?
cat > "$T/lp-want" <<'WANT'
TASK {"plan":"real","subject":"1. real: 1 open / 0 done","status":"in_progress","description":"**refund floor** -- real work"}
TASK {"plan":"trust","subject":"5. trust: 1 open / 0 done","status":"pending","description":"**authz \u5be9\u67e5 LOW** -- crosses the trust boundary"}
TASK {"plan":"mixed","subject":"6. mixed: 2 open / 0 done","status":"pending","description":"**mixed real** -- real"}
TASK {"plan":"cite","subject":"7. cite: 1 open / 0 done","status":"pending","description":"**importer bug** -- found in the \u5be9\u67e5 LOW of r1, a real bug"}
TASK {"plan":"adv","subject":"2. adv_low: 2 open / 0 done","status":"pending","description":"**advlow \u5be9\u67e5 LOW** -- leftovers of the review"}
TASK {"plan":"bill","subject":"3. bill_low: 1 open / 0 done","status":"pending","description":"**format only backend** -- low priority"}
TASK {"plan":"gate","subject":"4. gate_low: 1 open / 0 done","status":"pending","description":"**vendor fix** -- \u23f0 not before 2099-01-01"}
TASK {"plan":"default","subject":"default_low: 1 open / 0 done","status":"pending","description":"**untagged low** -- in default"}
WANT
check "low: tasks orders LOW-only plans after the real-work plans and before the undeclared default, display name in the subject, declared rank kept" \
  '[ $rc -eq 0 ] && diff <(grep "^TASK " "$T/lp4") "$T/lp-want" || { cat "$T/lp4"; false; }'
printf -- '- plan `head` rank 8\n- `P1` **head 審查 LOW** `plan:head` -- leftovers\n\n### from the tier 4 review\n' >> docs/backlog.md
git add -A && git commit -q --no-verify -m lp1b
"$ANT" backlog show --plans > "$T/lp4b" 2>&1
check "low: a heading after an entry is not part of it, so a trust word in the heading keeps nothing real" \
  'grep -q "^PLAN {\"name\":\"head\",.*\"low\":true,\"display\":\"head_low\"}" "$T/lp4b" || { cat "$T/lp4b"; false; }'
# Review lowplan r1 F1: a clock line under the NEXT heading is not the entry's time gate.
LPH="$T/lph"; mkdir -p "$LPH/docs"
(cd "$LPH" && git init -q . && git config user.email t@example.invalid && git config user.name t && trust "$LPH" &&
 printf -- '# Backlog\n\n- plan `b` rank 2\n\n### Section two\n\n- `P1` **real b** `plan:b` -- y\n\n### Notes\n\nRelease freeze \xe2\x8f\xb0 until 2099-01-01.\n' > docs/backlog.md &&
 git add -A && git commit -q --no-verify -m lph && "$ANT" backlog show --plans && "$ANT" backlog show) > "$T/lph1" 2>&1; rc=$?
check "low: a clock line with a future date under the next heading neither gates the entry above it nor makes its plan LOW-only" \
  '[ $rc -eq 0 ] && grep -q "^PLAN {\"name\":\"b\",.*\"low\":false,\"display\":\"b\"}" "$T/lph1" && grep -qF "TIME-GATED: 0" "$T/lph1" && ! grep -qF "b_low" "$T/lph1" || { cat "$T/lph1"; false; }'
sed -i -e 's/^- `P1` \*\*refund floor\*\*/- `P1` (fixed) **refund floor**/' -e 's/^- `P1` \*\*authz/- `P1` (fixed) **authz/' -e 's/^- `P2` \*\*mixed real\*\*/- `P2` (fixed) **mixed real**/' -e 's/^- `P2` \*\*importer bug\*\*/- `P2` (fixed) **importer bug**/' docs/backlog.md
git add -A && git commit -q --no-verify -m lp2
"$ANT" backlog tasks > "$T/lp5" 2>&1; rc=$?
check "low: when every open plan is LOW-only, the first of them in task order is in_progress" \
  '[ $rc -eq 0 ] && grep -qxF "TASK {\"plan\":\"adv\",\"subject\":\"2. adv_low: 2 open / 0 done\",\"status\":\"in_progress\",\"description\":\"**advlow \\u5be9\\u67e5 LOW** -- leftovers of the review\"}" "$T/lp5" && [ "$(grep -c "\"status\":\"in_progress\"" "$T/lp5")" -eq 1 ] || { cat "$T/lp5"; false; }'
printf -- '- `P1` **adv real** `plan:adv` -- real work again\n' >> docs/backlog.md
git add -A && git commit -q --no-verify -m lp3
"$ANT" backlog show --plans > "$T/lp6" 2>&1
"$ANT" backlog tasks > "$T/lp7" 2>&1
check "low: one real entry takes the suffix away and the plan back to its rank place" \
  'grep -q "^PLAN {\"name\":\"adv\",.*\"low\":false,\"display\":\"adv\"}" "$T/lp6" && grep -qF "\"subject\":\"2. adv: 3 open / 0 done\",\"status\":\"in_progress\"" "$T/lp7" || { cat "$T/lp6" "$T/lp7"; false; }'
check "low: the declared name and tags are never rewritten" 'grep -qxF -- "- plan \`adv\` rank 2 -- docs/plans/adv.md" docs/backlog.md && [ -z "$(git status --porcelain)" ]'
mkdir -p .ant && printf 'backlog_low_pri=P4\nbacklog_low_re=\n' > .ant/config
"$ANT" backlog show --plans > "$T/lp8" 2>&1; rc=$?
check "low: backlog_low_pri= and an empty backlog_low_re= set what counts as LOW" \
  '[ $rc -eq 0 ] && grep -q "^PLAN {\"name\":\"bill\",.*\"low\":false" "$T/lp8" && grep -q "^PLAN {\"name\":\"default\",.*\"low\":true,\"display\":\"default_low\"}" "$T/lp8" || { cat "$T/lp8"; false; }'
printf 'backlog_trust_re=vendor\n' > .ant/config
"$ANT" backlog show --plans > "$T/lp9" 2>&1
check "low: backlog_trust_re= names the trust marker" 'grep -q "^PLAN {\"name\":\"gate\",.*\"low\":false" "$T/lp9" || { cat "$T/lp9"; false; }'
for kv in 'backlog_low_re=(' 'backlog_trust_re=(' 'backlog_low_pri=P9'; do
  printf '%s\n' "$kv" > .ant/config
  "$ANT" backlog show > "$T/lp10" 2>&1; rc=$?
  check "low: a bad ${kv%%=*}= fails with exit 2 naming the key" '[ $rc -eq 2 ] && grep -qF "${kv%%=*}=" "$T/lp10" || { cat "$T/lp10"; false; }'
done
rm -f .ant/config
cd "$R" || exit 2

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
