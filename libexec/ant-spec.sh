#!/usr/bin/env bash
# ant spec find <words...>                       what already covers a requirement (writes nothing)
# ant spec new-feature <slug> [--because "<why>"] [--in <features dir>]
#                                                a new feature spec; refused while related ones exist
# ant spec next-id <feature>                     the next scenario id, never one used before
# ant spec lint                                  ids, tags, tests, decisions, Revisions, the index
# ant spec index                                 write the index lint compares against
#
# A feature spec is a long-lived .md file in a features directory (features=,
# default specs/features) holding ```gherkin blocks. Each scenario carries
# @S-<feature>-NNN, each Must NOT item @N-<feature>-NNN; tests name the ids
# they cover in a comment line (`# @S-x-001`, `// @S-x-001`), so scenario ->
# test is a grep in any language and a fixture string is not a reference. Revisions is append-only: one line per change, naming the ids it
# added (+), changed (~) or removed (-) and its decision (D-<n> or
# "decision: none -- <reason>"). A removed id is never reused.
#
# Reuse first: new-feature (and `ant record new decision`) refuse while ant
# spec find returns related ones, until --because says why none fits. The
# reason is written into the new file, where review sees it.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

# Lower-cased words of three letters or more, minus the commonest fillers.
words() {
  printf '%s\n' "$*" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9\n' ' ' | tr ' ' '\n' |
    grep -E '^[a-z0-9]{3,}$' | grep -vxE 'the|and|for|with|from|that|this|when|into|then|given|must|not|are|was|has|have|does' | sort -u
}

# Lines of every feature (headings, scenarios, steps, Must NOT items) and the
# title line of every decision, scored by the summed length of the query
# words each contains: "<score>\t<hits>\t<path>:<line>: <text>".
scored() {  # <word list file>
  local d
  {
    feature_files | while IFS= read -r f; do
      awk -v f="$f" '/^(#|  *(@|Feature|Scenario|Given|When|Then|And|But))|^- / { print f ":" NR ": " $0 }' "$f"
    done
    d="$(decisions_dir)"
    if [ -d "$d" ]; then
      find "$d" -name 'D-*.md' -type f | sort | while IFS= read -r f; do printf '%s:1: %s\n' "$f" "$(head -1 "$f")"; done
    fi
  } | awk -v wf="$1" 'BEGIN { while ((getline w < wf) > 0) if (w != "") q[++n] = w }
    { l = tolower($0); sub(/^[^:]*:[0-9]+: /, "", l); s = 0; h = 0
      for (i = 1; i <= n; i++) if (index(l, q[i])) { s += length(q[i]); h++ }
      if (s > 0) printf "%d\t%d\t%s\n", s, h, $0 }' | sort -t "$(printf '\t')" -k1,1nr -k3,3
}

cmd="${1:-}"; shift || true
case "$cmd" in
  find)
    [ "$#" -gt 0 ] || { echo "ant spec find: give the words of the requirement" >&2; exit 2; }
    wl="$(mktemp)"; words "$*" > "$wl"
    out="$(scored "$wl" | head -20 | cut -f3-)"; rm -f "$wl"
    if [ -z "$out" ]; then echo "ant spec find: nothing related"; exit 1; fi
    printf '%s\n' "$out"
    ;;

  new-feature)
    slug="${1:-}"; shift || true
    [[ "$slug" =~ $NAME_ERE ]] || { echo "ant spec new-feature: '$slug' is not a plain name (a-z, 0-9, -)" >&2; exit 2; }
    because="" into=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --because) because="${2:-}"; shift 2 ;;
        --in) into="${2:-}"; shift 2 ;;
        *) echo "ant spec new-feature: unknown option $1" >&2; exit 2 ;;
      esac
    done
    if [ -n "$into" ]; then
      into="${into%/}"
      features_dirs | grep -qx -- "$into" || { echo "ant spec new-feature: $into is not one of the features directories: $(features_dirs | tr '\n' ' ')"; exit 2; }
    fi
    for f in $(feature_files); do
      [ "$(basename "$f" .md)" = "$slug" ] && { echo "ant spec new-feature: $f exists -- revise it instead"; exit 1; }
    done
    wl="$(mktemp)"; words "${slug//-/ }" > "$wl"
    need=$(( ($(wc -l < "$wl") + 1) / 2 )); [ "$need" -ge 1 ] || need=1
    related="$(scored "$wl" | awk -F'\t' -v k="$need" '$2 >= k' | head -10 | cut -f3-)"; rm -f "$wl"
    if [ -n "$related" ] && [ -z "$because" ]; then
      echo "  related, revise one of these if it fits:"
      printf '%s\n' "$related" | sed 's/^/    /'
      echo "ant spec new-feature: refused -- related specs exist; to create anyway: --because \"<why none of them fits>\""
      exit 1
    fi
    dir="${into:-$(features_dirs | head -1)}"; mkdir -p "$dir"
    f="$dir/$slug.md"
    reason="${because:-nothing related existed (ant spec find)}"
    sed -e "s/{{slug}}/$slug/g" -e "s/{{title}}/${slug//-/ }/g" -e "s/{{date}}/$(date -u +%Y-%m-%d)/g" \
      "$ANT_HOME/skills/ant-mode/templates/feature.md" |
      awk -v r="$reason" '{ gsub(/\{\{reason\}\}/, r); print }' > "$f"
    echo "$ROOT/$f"
    echo "ant spec new-feature: created -- add scenarios with ids from: ant spec next-id $slug"
    ;;

  next-id)
    slug="${1:-}"
    [[ "$slug" =~ $NAME_ERE ]] || { echo "ant spec next-id: '$slug' is not a plain name" >&2; exit 2; }
    f="$(feature_files | while IFS= read -r x; do [ "$(basename "$x" .md)" = "$slug" ] && echo "$x"; done | head -1)"
    [ -n "$f" ] || { echo "ant spec next-id: no feature $slug" >&2; exit 2; }
    # Every id the file has ever held, so a removed one is never handed out.
    h="$({ cat "$f"; git log --all -p --format= -- "$f" 2>/dev/null; } | grep -oE "S-$slug-[0-9]+" | sed "s/^S-$slug-0*//" | grep -E '^[0-9]+$' | sort -n | tail -1)"
    printf 'S-%s-%03d\n' "$slug" "$(( ${h:-0} + 1 ))"
    ;;

  index|lint)
    feats="$(feature_files)"
    scan="$(mktemp)"; tests_ids="$(mktemp)"
    for f in $feats; do feature_scan "$f" | sed "s|^|$f$(printf '\t')|"; done > "$scan"
    # path<TAB>id for every @id a test file names.
    test_files | while IFS= read -r t; do
      test_tags "$t" | sed "s|^|$t$(printf '\t')|"
    done > "$tests_ids"
    ddir="$(decisions_dir)"
    # Decisions of a feature: those whose Features header names it, and those
    # its Revisions name.
    decisions_of() {  # <feature file>
      local slug; slug="$(basename "$1" .md)"
      { feature_revisions "$1" | grep -oE 'D-[0-9]+'
        [ -d "$ddir" ] && grep -lE "^\| Features \|.*(^|[ ,|])$slug([ ,|]|$)" "$ddir"/D-*.md 2>/dev/null | sed 's|.*/||' | grep -oE '^D-[0-9]+'
      } | sort -u | tr '\n' ' ' | sed 's/ $//'
    }
    render_index() {
      echo "# Specs index"
      echo
      echo "Generated by \`ant spec index\`; \`ant spec lint\` fails when it is stale."
      echo
      echo "| Feature | File | Scenarios | Tests | Decisions |"
      echo "|---|---|---|---|---|"
      for f in $feats; do
        slug="$(basename "$f" .md)"
        ns="$(awk -F'\t' -v f="$f" '$1 == f && $2 == "S"' "$scan" | wc -l | tr -d ' ')"
        nt="$(awk -F'\t' -v s="$slug" '$2 ~ "^[SN]-" s "-[0-9]+$" { print $1 }' "$tests_ids" | sort -u | wc -l | tr -d ' ')"
        echo "| $slug | $f | $ns | $nt | $(decisions_of "$f") |"
      done
      echo
      echo "| Id | Feature | Scenario | Tests |"
      echo "|---|---|---|---|"
      awk -F'\t' '$2 == "S" && $3 != "-"' "$scan" | while IFS="$(printf '\t')" read -r f _ id _ title _; do
        echo "| $id | $(basename "$f" .md) | $title | $(awk -F'\t' -v i="$id" '$2 == i { print $1 }' "$tests_ids" | sort -u | tr '\n' ' ' | sed 's/ $//') |"
      done
    }
    idx="$(index_path)"
    if [ "$cmd" = index ]; then
      [ -n "$idx" ] || { echo "ant spec index: index= is empty in .ant/config -- no index kept"; rm -f "$scan" "$tests_ids"; exit 0; }
      { mkdir -p "$(dirname "$idx")" && render_index > "$idx"; } || { rm -f "$scan" "$tests_ids"; echo "ant spec index: FAILED (cannot write $idx)"; exit 1; }
      rm -f "$scan" "$tests_ids"
      echo "ant spec index: wrote $idx"; exit 0
    fi

    problems=0
    say_bad() { echo "  ✗ $*"; problems=$((problems + 1)); }
    # Tags: every scenario and Must NOT item has one, of its own file.
    while IFS="$(printf '\t')" read -r f kind id line title _; do
      slug="$(basename "$f" .md)"
      if [ "$id" = "-" ]; then
        if [ "$kind" = S ]; then say_bad "$f:$line: a Scenario without a @S-$slug-NNN tag ($title)"
        else say_bad "$f:$line: a Must NOT item without a @N-$slug-NNN tag"; fi
        continue
      fi
      [[ "$id" =~ ^[SN]-$slug-[0-9]{3,}$ ]] || say_bad "$f:$line: $id belongs to another feature, not this file ($slug)"
    done < "$scan"
    # Unique across every feature.
    for id in $(awk -F'\t' '$3 != "-" { print $3 }' "$scan" | sort | uniq -d); do
      say_bad "$id is used more than once: $(awk -F'\t' -v i="$id" '$3 == i { printf "%s:%s ", $1, $4 }' "$scan")"
    done
    for f in $feats; do
      # Revisions is append-only against HEAD.
      if git cat-file -e "HEAD:$f" 2>/dev/null; then
        old="$(git show "HEAD:$f" | feature_revisions -)"
        now="$(feature_revisions "$f")"
        n_old="$(printf '%s' "$old" | grep -c '^')"
        [ "$(printf '%s\n' "$now" | head -n "$n_old")" = "$old" ] ||
          say_bad "$f: Revisions changed against HEAD -- it is append-only; add a line instead"
      fi
      # A removed id stays removed.
      for id in $(feature_revisions "$f" | grep -oE '(^|[[:space:]])-[SN]-[a-z0-9-]+-[0-9]+' | sed 's/^[[:space:]]*-//' | sort -u); do
        awk -F'\t' -v i="$id" '$3 == i { found = 1 } END { exit !found }' "$scan" &&
          say_bad "$f: $id was removed (Revisions) and is tagged again -- ids are never reused; ant spec next-id $(basename "$f" .md)"
      done
      # Decisions the Revisions name exist.
      for d in $(feature_revisions "$f" | grep -oE 'D-[0-9]+' | sort -u); do
        { ls "$ddir/$d-"*.md >/dev/null 2>&1 || [ -f "$ddir/$d.md" ]; } || say_bad "$f: Revisions names $d, and there is no such decision in $ddir"
      done
    done
    # Scenario <-> test, both ways.
    for id in $(awk -F'\t' '$3 != "-" { print $3 }' "$scan" | sort -u); do
      awk -F'\t' -v i="$id" '$2 == i { found = 1 } END { exit !found }' "$tests_ids" ||
        say_bad "$id: no test names it -- tag the test that covers it with @$id"
    done
    while IFS="$(printf '\t')" read -r t id; do
      awk -F'\t' -v i="$id" '$3 == i { found = 1 } END { exit !found }' "$scan" ||
        say_bad "$t names @$id, which no feature defines (a removed scenario's test?)"
    done < "$tests_ids"
    # S-spec-lint-007: a scenario tagged @property maps to a test that calls a
    # property-based library between its tag comment and the next one, or it
    # says why not ("# no-property: <reason>").
    np=0 npt=0 npe=0
    PBT='@given\(|RuleBasedStateMachine|hypothesis\.stateful|fc\.assert\(|fc\.commands\(|fc\.(async)?[mM]odelRun\(|rapid\.Check\(|\.Repeat\(map\[string\]func|proptest!|prop_state_machine!|@Property|@antithesishq/bombadil'
    PBT_SAID="hypothesis @given / RuleBasedStateMachine, fast-check fc.assert / fc.commands, rapid.Check / t.Repeat, proptest! / prop_state_machine!, jqwik @Property, a Bombadil spec"
    while IFS="$(printf '\t')" read -r pid pstate; do
      [ -n "$pid" ] || continue
      np=$((np + 1))
      case "$pstate" in
        ok) npe=$((npe + 1)); continue ;;
        empty) say_bad "$pid: '# no-property:' excuses nothing without a reason"; continue ;;
      esac
      found=""
      while IFS= read -r t; do
        [ -n "$t" ] || continue
        # The window: from the tag comment naming the id to the next tag comment.
        if grep -qE -- "$PBT" <<<"$(awk -v id="@$pid" '
            /^[[:space:]]*(#|\/\/|--|;|\*|\/\*)[[:space:]]*@[SN]-/ {
              on = 0
              n = split($0, w, /[^A-Za-z0-9@-]+/)
              for (i = 1; i <= n; i++) if (w[i] == id) on = 1
              next
            }
            on' "$t")"; then found="$t"; break; fi
      done < <(awk -F'\t' -v i="$pid" '$2 == i { print $1 }' "$tests_ids" | sort -u)
      if [ -n "$found" ]; then npt=$((npt + 1))
      else say_bad "$pid: tagged @property, and no test naming it calls a property-based library between its tag and the next (looked for: $PBT_SAID) -- or add '# no-property: <reason>' to the scenario"
      fi
    done < <(for f in $feats; do
      awk 'function flush() { if (prop && id != "") print id "\t" st; prop = 0; id = "" }
        /^```gherkin/ { inf = 1; next }
        inf && /^```[[:space:]]*$/ { flush(); inf = 0; next }
        inf {
          line = $0; sub(/^[[:space:]]+/, "", line)
          if (line ~ /^@/) {
            flush(); st = "none"; n = split(line, w, /[[:space:]]+/)
            for (i = 1; i <= n; i++) { if (w[i] ~ /^@S-/) id = substr(w[i], 2); if (w[i] == "@property") prop = 1 }
            next
          }
          if (line ~ /^#[[:space:]]*no-property:/) {
            r = line; sub(/^#[[:space:]]*no-property:[[:space:]]*/, "", r); st = (r == "" ? "empty" : "ok")
          }
        }
        END { flush() }' "$f"
    done)
    [ "$np" -gt 0 ] || echo "  - no scenario is tagged @property: nothing to check for property-based tests"
    # Decisions name features that exist.
    if [ -d "$ddir" ]; then
      for d in "$ddir"/D-*.md; do
        [ -f "$d" ] || continue
        row="$(grep -m1 '^| Features |' "$d" | cut -d'|' -f3)"
        for slug in $(printf '%s' "$row" | tr ',' ' '); do
          grep -q "/$slug\.md$" <<<"$feats" || say_bad "$(basename "$d" .md): Features names $slug, and no feature has that name"
        done
      done
    fi
    # The index is current.
    if [ -n "$idx" ] && [ -n "$feats" ]; then
      if [ ! -f "$idx" ]; then say_bad "$idx is missing -- ant spec index"
      elif [ "$(render_index)" != "$(cat "$idx")" ]; then say_bad "$idx is stale -- ant spec index"
      fi
    fi
    nf="$(printf '%s' "$feats" | grep -c '^')"
    ns="$(awk -F'\t' '$2 == "S"' "$scan" | wc -l | tr -d ' ')"
    nt="$(cut -f1 "$tests_ids" | sort -u | grep -c '^')"
    rm -f "$scan" "$tests_ids"
    pr=""; [ "$np" -eq 0 ] || pr=", $np property: $npt tested, $npe excused"
    if [ "$problems" -eq 0 ]; then echo "ant spec lint: OK ($nf features, $ns scenarios, $nt tests$pr)"
    else echo "ant spec lint: $problems problem(s)"; exit 1; fi
    ;;

  *) echo "ant spec: find | new-feature | next-id | lint | index" >&2; exit 2 ;;
esac
