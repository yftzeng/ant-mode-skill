#!/usr/bin/env bash
# ant push-scope [<upstream>] -- what a push would carry, and which of those
# commits no green gate ever cleared.
#
# A push carries the branch, not "my commits": in a shared working tree another
# session's commits are on it too, and a commit made after the last green gate
# was never checked. scripts/commit.sh writes <logs_dir>/ant/last-gate on every green
# commit; a commit that is not an ancestor of that one is flagged.
#
# A commit whose spec was approved by no one (trailer "Spec-approval: auto",
# approval=auto) is named too, with the command that shows its spec diff:
# with auto approval this is where a human reviews the spec, after the fact.
# It does not change the verdict. Nor does a Floor-override or
# Evidence-tier-override trailer, nor UI walk debt (Evidence-walk-debt), each
# named and counted the same way, nor a review budget override or stop
# (Evidence-budget-override, Evidence-budget-stop, Evidence-budget-raise), each named.
#
# S-commit-015: a commit that changes the security_lens_names= line of
# .ant/config, or whose Evidence-security names a lens its parent's
# .ant/config does not list, is shown for a human to read: ant evidence
# cannot see a key the change added itself on the trunk, a detached HEAD or
# with no base. Without a Lens-override trailer (scripts/commit.sh
# --lens-because) it makes the verdict FAILED. A merge counts only when its
# line matches none of its parents'; lens names come from every
# Evidence-security line and trailer, a Lens-override from the trailers only.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

# Not "${1:-@{u}}": the "}" of @{u} ends the expansion early, so a named
# upstream became "<name>}" and never resolved.
# -v prints every commit in full; by default a commit with nothing to say is
# its short sha and subject (S-commit-007).
verbose="" up="" named=""
for a in "$@"; do case "$a" in -v) verbose=1 ;; *) up="$a" named=1 ;; esac; done
[ -n "$up" ] || up='@{u}'
# S-commit-020: with no upstream and no origin/<branch>, and no base named,
# origin's default branch: refs/remotes/origin/HEAD's target, else
# refs/remotes/origin/main, else .../master (a clone made before origin/HEAD
# was recorded has none), said on its own line. Full refs, so a tag of the
# same short name never stands for it (review r1, opus L1). A base named that
# does not resolve never falls to it.
if ! git rev-parse -q --verify "$up" >/dev/null; then
  branch="$(git symbolic-ref -q --short HEAD || true)"
  def="" how=""
  d="$(git symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null)" || d=""
  case "$d" in
    refs/remotes/origin/?*) git rev-parse -q --verify "$d^{commit}" >/dev/null && def="$d" how="origin's default branch" ;;
  esac
  if [ -z "$def" ]; then
    for b in main master; do
      git show-ref --verify -q -- "refs/remotes/origin/$b" 2>/dev/null || continue
      def="refs/remotes/origin/$b" how="origin/HEAD is not set"; break
    done
  fi
  if [ -n "$branch" ] && git rev-parse -q --verify "origin/$branch" >/dev/null; then up="origin/$branch"
  elif [ -z "$named" ] && [ -n "$def" ]; then
    up="$def"; printf '  (no upstream: comparing with %s, %s)\n' "${def#refs/remotes/}" "$how" | strip_unsafe
  elif [ -n "$named" ]; then echo "ant push-scope: $up is not a commit here, and no origin/<branch> -- name one" | strip_unsafe >&2; exit 2
  else echo "ant push-scope: no upstream for this branch, no origin/<branch>, no origin/HEAD, origin/main or origin/master -- name one, or run git remote set-head origin --auto" >&2; exit 2; fi
fi

gate="" lg="$(logs_abs)/ant/last-gate" grc=0 lgt=""
# S-antchup-011: a local record, read through lib.sh logs_file; one git tracks
# came with history and names no gate of this machine's.
if { [ -e "$lg" ] || [ -L "$lg" ]; } && git_tracks "$lg"; then grc=2; else lgt="$(logs_file ant/last-gate 4096)" || grc=$?; fi
[ "$grc" -ne 0 ] || gate="$(sed -n 's/^commit //p' <<<"$lgt")"
[ "$grc" -ne 2 ] || printf '  ! last-gate record %s %s\n' "${lg#"$ROOT"/}" "$REPO_FILE_NOTREAD (or tracked by git)" | strip_unsafe
if [ -n "$gate" ] && ! git cat-file -e "$gate^{commit}" 2>/dev/null; then gate=""; fi
# S-commit-020: last-gate is one file per checkout, so a gate run in another
# worktree of this clone (or in the main checkout, before a fast-forward here)
# was not seen. Every other worktree's record is read as this one's is:
# through repo_file, inside that worktree, not tracked by git there. An
# absolute logs_dir= is one file for all of them, read above.
# One line per record: "<commit id><TAB><checkout>", the checkout empty for
# this one's own, so a clearance by another names it (docubank review r1,
# opus-lens L1).
gates="${gate:+$gate	}"
case "$(logs_dir)" in
  /*) ;;
  *)
    # -z is git 2.36 or later; an older git reads no other checkout, and says
    # so (review r1, sonnet L1, opus L4).
    if ! git worktree list --porcelain -z >/dev/null 2>&1; then
      echo "  ! other checkouts' last-gate records not read: git worktree list --porcelain -z needs git 2.36 or later"
    fi
    while IFS= read -r -d '' wl; do
      case "$wl" in "worktree "*) ;; *) continue ;; esac
      wr="$(real_dir "${wl#worktree }")" || continue
      [ "$wr" != "$REPO_TOP" ] || continue
      wf="$wr/$(logs_dir)/ant/last-gate" wrc=0
      wt_t="$(REPO_TOP="$wr"
        { [ -e "$wf" ] || [ -L "$wf" ]; } || exit 1
        ! git_tracks "$wf" || exit 2
        repo_file "$wf" 4096)" || wrc=$?
      [ "$wrc" -ne 2 ] || printf '  ! last-gate record %s %s\n' "$wf" "$REPO_FILE_NOTREAD (or tracked by git)" | strip_unsafe
      [ "$wrc" -eq 0 ] || continue
      wg="$(sed -n '/^commit /{s///p;q;}' <<<"$wt_t")"
      # A commit id only, never a name this checkout resolves (HEAD, a
      # branch) (review r1, opus L2).
      [[ "$wg" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] || continue
      git cat-file -e "$wg^{commit}" 2>/dev/null || continue
      # Only a commit in this checkout's own history: whatever gate it ran
      # (its gate=, the Makefile or script behind it, .ant/gauntlet.conf)
      # is then in what is pushed. This checkout's own record is not held to
      # this (unchanged; backlog: a record left by a branch switch clears).
      # A branch that weakened its gate and never reached HEAD clears
      # nothing here (docubank review r1 opus-lens M1; pushscope2 r1
      # opus M1: comparing gate= lines missed a weakened Makefile). Skipped
      # without a line: most worktrees hold branches ahead of HEAD.
      git merge-base --is-ancestor "$wg" HEAD 2>/dev/null || continue
      gates="${gates:+$gates
}$wg	$wr"
    done < <(git worktree list --porcelain -z 2>/dev/null)
    ;;
esac
[ -n "$gates" ] || echo "  (no record of a green gate in ${lg#"$ROOT"/} -- every commit is unchecked)"

fdirs="$(features_dirs | tr '\n' ' ' | sed 's/ $//')"
total=0 flagged=0 unreviewed=0 overridden=0 nosec=0 walkdebt=0 lensn=0 lensred=0
lens_lines() {  # <config text> -- its security_lens_names= lines, as one line
  grep -E '^security_lens_names=' <<<"$1" | paste -sd ' ' - || true
}
while IFS= read -r c; do
  [ -n "$c" ] || continue
  total=$((total + 1))
  line="$(git log -1 --format='%h %cI %an  %s' "$c")"
  note=""
  # A here-string: `git log | grep -q` under pipefail can SIGPIPE the writer.
  if grep -q '^Spec-approval: auto' <<<"$(git log -1 --format=%B "$c")"; then
    note="  -- spec approved by no one; review: git show $(git rev-parse --short "$c") -- $fdirs"
    unreviewed=$((unreviewed + 1))
  fi
  # A floor the author went below (S-commit-006): named, so the reason is read
  # before it leaves, the way an auto-approved spec is.
  ov="$(git log -1 --format=%B "$c" | sed -n 's/^Floor-override: /floor override: /p; s/^Evidence-tier-override: /tier override: /p' | paste -sd ';' -)"
  if [ -n "$ov" ]; then note="$note  -- $ov"; overridden=$((overridden + 1)); fi
  # S-commit-007: tier 3-4 work, by its trailer or by its files' floor, leaves
  # with a security review: its own Evidence-security, or a recorded one.
  need_rc=0; why="$(needs_security "$c")" || need_rc=$?
  [ "$need_rc" -lt 2 ] || { echo "ant push-scope: ${why#! } in .ant/config does not compile" >&2; exit 2; }
  cov_rc=0
  if [ "$need_rc" -eq 0 ] && ! grep -q '^Evidence-security: ' <<<"$(git log -1 --format=%B "$c")"; then
    cov_rc=0; security_covered "$c" || cov_rc=$?
    [ "$cov_rc" -lt 2 ] || { echo "ant push-scope: .ant/security-reviewed.tsv cannot be read at HEAD -- an error, not \"no review\"" >&2; exit 2; }
  fi
  # S-commit-008: a red commit is covered by its change's evidence commit.
  if [ "$cov_rc" -eq 1 ] && by="$(red_covered "$c")"; then
    cov_rc=0; note="$note  -- red: covered by $by"
  fi
  # S-evidence-017: a fix no reviewer saw is named, like an override.
  uvf="$(sed -n 's/^Evidence-unverified: //p' <<<"$(git log -1 --format=%B "$c")" | head -1)"
  [ -z "$uvf" ] || note="$note  -- unverified fix: $(tr -d '[:cntrl:]' <<<"$uvf")"
  # S-evidence-027: a UI journey not verified is debt, listed before it leaves.
  wd="$(sed -n 's/^Evidence-walk-debt: //p' <<<"$(git log -1 --format=%B "$c")" | tr -d '[:cntrl:]' | paste -sd ';' -)"
  if [ -n "$wd" ]; then note="$note  -- UI walk debt: $wd"; walkdebt=$((walkdebt + 1)); fi
  # S-review-budget-002 S-review-budget-005: a review past its budget, on the
  # operator's words, is named like an override.
  bov="$(sed -n 's/^Evidence-budget-override: //p' <<<"$(git log -1 --format=%B "$c")" | head -1)"
  [ -z "$bov" ] || note="$note  -- review budget override: $(strip_unsafe <<<"$bov")"
  bst="$(sed -n 's/^Evidence-budget-stop: //p' <<<"$(git log -1 --format=%B "$c")" | head -1)"
  [ -z "$bst" ] || note="$note  -- review budget stop: $(strip_unsafe <<<"$bst")"
  brs="$(sed -n 's/^Evidence-budget-raise: //p' <<<"$(git log -1 --format=%B "$c")" | head -1)"
  [ -z "$brs" ] || note="$note  -- review budget raise: $(strip_unsafe <<<"$brs")"
  # S-commit-015: the security lens line, and a lens the parent did not list.
  # A merge is judged against every parent: listed only when its line matches
  # none of them, a lens only when none lists it (review r3, M1). The root
  # commit has one empty parent. Lens names come from every Evidence-security
  # line of the message and every trailer value, unfolded: a body line still
  # clears the security review (lib.sh security_covered), so it is checked
  # too (review r4, M1, L1). Lens-override is read from the trailers only.
  lhit="" lmatch=0 pall="" pl1="" first=1
  cc="$(git show "$c:.ant/config" 2>/dev/null)" || cc=""
  cl="$(lens_lines "$cc")"
  pars="$(git rev-list --parents -n1 "$c")"; pars="${pars#* }"; [ "$pars" != "$c" ] || pars=""
  for p in ${pars:-ROOT}; do
    pc=""
    [ "$p" = ROOT ] || pc="$(git show "$p:.ant/config" 2>/dev/null)" || pc=""
    pl="$(lens_lines "$pc")"
    [ "$first" -eq 0 ] || pl1="$pl"; first=0
    [ "$pl" != "$cl" ] || lmatch=1
    # Here-strings, not pipes into head or grep -q (S-sigpipe-scan).
    pn="$(lens_names_parse "$(sed -n '/^security_lens_names=/{s///p;q;}' <<<"$pc")")" || pn=""
    pall="${pall:+$pall
}$pn"
  done
  [ "$lmatch" -eq 1 ] || lhit="security_lens_names= changed: ${pl1:-(unset)} -> ${cl:-(unset)}"
  if [ "$(wc -w <<<"$pars")" -gt 1 ]; then nolist="which no parent's .ant/config lists"
  else nolist="which its parent's .ant/config does not list"; fi
  lts=() seen=""
  while IFS= read -r sect; do
    sect="${sect%% (classes:*}"; IFS=',' read -r -a more <<<"$sect"; lts+=(${more[@]+"${more[@]}"})
  done <<<"$(sed -n 's/^Evidence-security: //p' <<<"$(git log -1 --format=%B "$c")")
$(git log -1 --format='%(trailers:key=Evidence-security,valueonly,unfold)' "$c")"
  for t in ${lts[@]+"${lts[@]}"}; do
    t="${t#"${t%%[![:space:]]*}"}"; t="${t%"${t##*[![:space:]]}"}"; t="$(tr '[:upper:]' '[:lower:]' <<<"$t")"
    case "$t" in ""|security-audit|security-review) continue ;; esac
    ! grep -qxF -- "$t" <<<"$seen" || continue
    seen="$seen
$t"
    grep -qxF -- "$t" <<<"$pall" || lhit="${lhit:+$lhit; }Evidence-security names $t, $nolist"
  done
  if [ -n "$lhit" ]; then
    lensn=$((lensn + 1))
    lov="$(grep '[^[:space:]]' <<<"$(git log -1 --format='%(trailers:key=Lens-override,valueonly,unfold)' "$c")" | paste -sd ';' -)" || lov=""
    if [ -n "$lov" ]; then note="$note  -- security lens: $(strip_unsafe <<<"$lhit") (Lens-override: $(strip_unsafe <<<"$lov"))"
    else
      # --rebase-merges: a plain rebase -i flattens a merge; the new commit is
      # past the last green gate, so the gate runs again (review r5, L2).
      trl="add a Lens-override trailer as the message's own last paragraph, by amending (git commit --amend --trailer 'Lens-override: <why>' (git 2.32 or later)) or rebasing (git rebase -i --rebase-merges, reword), then re-run the gate"
      # S-commit-015: the fix this commit can take. commit.sh takes
      # --lens-because only for a commit that changes the line, and never
      # makes a merge (review r3, L2).
      if [ "$lmatch" -eq 0 ] && [ "$(wc -w <<<"$pars")" -le 1 ]; then
        fix="make it again with scripts/commit.sh --lens-because \"<why>\", or $trl"
      else
        fix="$trl"
      fi
      note="$note  -- security lens: $(strip_unsafe <<<"$lhit") -- no Lens-override; $fix"; lensred=$((lensred + 1))
    fi
  fi
  if [ "$cov_rc" -eq 1 ]; then
    if hotfix_open "$c"; then
      note="$note  -- hotfix: security review owed at ant hotfix clear ($why)"
    else
      note="$note  -- no security review ($why; record one in .ant/security-reviewed.tsv)"; nosec=$((nosec + 1))
    fi
  fi
  cleared="" by=""
  while IFS=$'\t' read -r g gw; do
    [ -n "$g" ] || continue
    if git merge-base --is-ancestor "$c" "$g"; then
      cleared=1
      [ -z "$gw" ] || by="$(printf "  -- cleared by %s's record" "$gw" | strip_unsafe)"
      break
    fi
  done <<<"$gates"
  if [ -n "$cleared" ]; then
    # Every commit gets a line -- another session's commit too; one
    # with nothing to say is its short sha and subject unless -v.
    if [ -n "$note$verbose" ]; then echo "  ✓ $line$note$by"
    else echo "  ✓ $(git log -1 --format='%h %s' "$c")$by"; fi
  else
    echo "  ✗ $line  -- after the last green gate$note"; flagged=$((flagged + 1))
  fi
done < <(git rev-list --reverse "$up..HEAD")

# Open hotfixes ride along with a push until a full gate pays them back. The
# ledger is read through lib.sh hotfix_ledger (S-antchup-011, S-antchup-012).
hl="$(logs_abs)/hotfix.tsv" hrc=0
ht="$(hotfix_ledger)" || hrc=$?
if [ "$hrc" -eq 2 ]; then
  printf '  ! hotfix ledger %s %s\n' "${hl#"$ROOT"/}" "$HOTFIX_LEDGER_NOTREAD" | strip_unsafe
elif [ "$hrc" -eq 0 ]; then
  awk -F'\t' '$5 == "open" { printf "  ! hotfix %s open since %s: %s\n", substr($1, 1, 7), $2, $3 }' <<<"$ht" | strip_unsafe
fi
[ "$unreviewed" -eq 0 ] || echo "  $unreviewed commit(s) carry a spec approved by no one -- read their spec diffs before pushing"
[ "$overridden" -eq 0 ] || echo "  $overridden commit(s) carry a floor or tier override -- read each reason before pushing"
[ "$walkdebt" -eq 0 ] || echo "  $walkdebt commit(s) carry UI walk debt (NOT VERIFIED / INCONCLUSIVE journeys) -- listed debt: walk them, or say so where you deploy"
[ "$lensn" -eq 0 ] || echo "  $lensn commit(s) change the security lens (security_lens_names=, or a lens the parent did not list) -- read each before pushing"
if [ "$nosec" -gt 0 ] || [ "$lensred" -gt 0 ]; then
  if [ "$flagged" -eq 0 ]; then g="all $total cleared by the last green gate"; else g="$flagged of $total not cleared by the last green gate"; fi
  why=""
  [ "$nosec" -eq 0 ] || why="$nosec commit(s) of tier 3-4 work carry no security review -- review them with a lens and record it in .ant/security-reviewed.tsv"
  [ "$lensred" -eq 0 ] || why="${why:+$why; }$lensred commit(s) change security_lens_names= or name a lens their parent's .ant/config does not list, with no Lens-override -- a human reads each, then clears it as its line says (a Lens-override trailer)"
  echo "ant push-scope: FAILED ($why; $g)"
  exit 1
fi
if [ "$flagged" -eq 0 ]; then
  echo "ant push-scope: OK ($total commit(s) ahead of ${up#refs/remotes/}, all cleared by the last green gate)"
else
  echo "ant push-scope: $flagged of $total commit(s) ahead of ${up#refs/remotes/} not cleared by the last green gate -- check each before pushing"
  exit 1
fi
