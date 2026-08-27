#!/bin/bash
# The mechanical half of the dream pass: everything the dreamer subagent must not be trusted with.
#
#   dream.sh --gather <scope>    assemble and print the dreamer's whole input
#   dream.sh --apply <scope>     verify the dreamer's verdict, execute it, and journal it
#   dream.sh --check             assert both halves against a fixture vault
#
# The four verbs and the two graft roles are in the README. What the dreamer does with this input is
# in agents/dreamer.md.

set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/inhabit.sh"

# A scope over the ceiling needs the design revisited, so this refuses rather than trimming.
CEILING=${CEILING:-60000}
# A scope full of PR-named notes would otherwise stall the dream on `gh` alone.
PR_LOOKUPS=20

die() { echo "dream: $*" >&2; exit 1; }

field() { sed -n "s/^$2: *//p" "$1" | head -1; }

# Inbound wikilinks for every note, split by line shape. A `## Relations` line is the whole
# reference, so a removal deletes it. A link inside a sentence cannot be repaired mechanically, and
# that is what blocks a bury or a graft donor.
#
# One pass over the whole store, not over the scope, because a prose reference blocks from anywhere.
inbound() {
  grep -rn '\[\[' --include='*.md' "$MEM" 2>/dev/null | awk '
    {
      split($0, part, ":")
      file = part[1]; sub(/.*\//, "", file); sub(/\.md$/, "", file)
      line = $0; sub(/^[^:]*:[^:]*:/, "", line)
      mechanical = (line ~ /^- [a-z_]+ \[\[[^]]*\]\]$/)
      rest = line
      while (match(rest, /\[\[[^]|]*/)) {
        target = substr(rest, RSTART + 2, RLENGTH - 2)
        rest = substr(rest, RSTART + RLENGTH)
        if (target == file) continue
        seen[target] = 1
        if (mechanical) mech[target]++; else prose[target]++
      }
    }
    END { for (t in seen) print t, mech[t] + 0, prose[t] + 0 }
  '
}

# Merge state is real evidence that is not in the note, so the model gets it as a fact rather than
# the wrapper gating on it. `gh` resolves against the working directory's repo, which is only the
# right repo for the scope that working directory names.
pr_state() {
  local dir=$1 scope=$2 f base number count=0
  if [ "$scope" != "$(repo_here)" ]; then
    echo "_Not gathered: \`gh\` resolves against the working directory's repo, which is not $scope._"
    return
  fi
  for f in "$dir"/*.md; do
    base=${f##*/}; base=${base%.md}
    number=$(printf '%s' "$base" | sed -n 's/^pr-\{0,1\}\([0-9][0-9]*\).*/\1/p')
    [ -n "$number" ] || continue
    count=$((count + 1))
    if [ "$count" -gt "$PR_LOOKUPS" ]; then
      echo "_Capped at $PR_LOOKUPS lookups. The rest were not gathered._"
      return
    fi
    echo "- $base: $(gh pr view "$number" --json state --jq .state 2>/dev/null || echo UNKNOWN)"
  done
  [ "$count" -gt 0 ] || echo "_No note in this scope is named after a pull request._"
}

# Graft candidates as facts, never as a gate. Both Anthropic tiers missed the one hand-verified
# graft with the whole scope in context, so this closes a recall gap the model has on its own.
#
# Mutual nearest neighbour, not a global top-N. Absolute cosine tracks how dense a note's
# neighbourhood is, so a global rank buries the sparse-region pairs that are the graft case worth
# catching — measured on `talaria`, where the known-good pair ranks 28th of 1891 globally and first
# for both of its own notes.
neighbours() {
  python3 - "$1" <<'PY'
import json, os, sys, urllib.request

directory = sys.argv[1]
names = sorted(f[:-3] for f in os.listdir(directory) if f.endswith('.md'))


def embed(text):
    # `/api/embed`, not the legacy `/api/embeddings`: the old route returns HTTP 500 on a note past
    # its context window, and this one truncates instead.
    request = urllib.request.Request(
        'http://localhost:11434/api/embed',
        data=json.dumps({'model': 'nomic-embed-text', 'input': text}).encode(),
        headers={'Content-Type': 'application/json'})
    vector = json.load(urllib.request.urlopen(request, timeout=60))['embeddings'][0]
    length = sum(value * value for value in vector) ** 0.5
    return [value / length for value in vector]


try:
    vectors = []
    for name in names:
        with open(os.path.join(directory, name + '.md')) as handle:
            # The `clustering:` prefix is what nomic-embed-text wants for a symmetric comparison.
            vectors.append(embed('clustering: ' + handle.read()))
except Exception as error:
    print('_Not gathered: %s. Propose grafts from the notes alone._' % error)
    sys.exit(0)

best = []
for i, one in enumerate(vectors):
    scores = [(sum(a * b for a, b in zip(one, other)), j)
              for j, other in enumerate(vectors) if j != i]
    best.append(max(scores) if scores else (0, -1))

pairs = sorted({(min(i, best[i][1]), max(i, best[i][1]), round(best[i][0], 3))
                for i in range(len(vectors)) if best[i][1] >= 0 and best[best[i][1]][1] == i},
               key=lambda pair: -pair[2])
for i, j, score in pairs:
    print('- %s + %s (%.3f)' % (names[i], names[j], score))
if not pairs:
    print('_No pair in this scope is the closest note to both of its own halves._')
PY
}

count() { [ -n "$1" ] || { echo 0; return; }; printf '%s\n' "$1" | wc -l | tr -d ' '; }

# Inbound counts cover the whole store, so drop the targets that are not notes of this scope.
join_scope() {
  local names; names=$(printf '%s\n' "$1" | sed -e 's|.*/||' -e 's|\.md$||')
  NAMES="$names" awk '
    BEGIN { split(ENVIRON["NAMES"], list, "\n"); for (i in list) mine[list[i]] = 1; found = 0 }
    $1 in mine { printf "- %s: %s relations, %s prose\n", $1, $2, $3; found = 1 }
    END { if (!found) print "_No note in this scope is the target of a wikilink._" }
  ' | sort
}

render() {
  local f=$1 new=$2 base mark buried
  base=${f##*/}; base=${base%.md}
  mark=""
  case "$new" in *"$f"*) mark=" **NEW**" ;; esac
  buried=$(field "$f" buried)
  [ -z "$buried" ] || mark=" buried $buried"
  printf '\n### %s — %s%s\n\n````\n' "$base" "$(field "$f" title)" "$mark"
  cat "$f"
  printf '````\n'
}

gather() {
  local scope=$1 dir grave stamp snapshot notes buried new marking out

  dir=$(scope_dir "$scope")
  [ -n "$dir" ] && [ -d "$dir" ] || die "no such scope: $scope"
  grave="$GRAVEYARD/$scope"
  # One file per scope, and its mtime is the whole of the state. `find -newer` then gives the delta
  # with no timestamp to parse and no verdict history to accumulate.
  stamp="$STATE/$scope"
  snapshot="$STATE/$scope.snapshot"

  notes=$(find "$dir" -maxdepth 1 -name '*.md' | sort)
  buried=""
  [ -d "$grave" ] && buried=$(find "$grave" -maxdepth 1 -name '*.md' | sort)

  marking=delta
  if [ -f "$stamp" ]; then
    new=$(find "$dir" -maxdepth 1 -name '*.md' -newer "$stamp" | sort)
    # More than half the scope means a fresh Obsidian Sync touched every file rather than real
    # churn. An unguarded delta there relitigates the whole graveyard against the whole scope.
    if [ "$(count "$new")" -gt $(( $(count "$notes") / 2 )) ]; then
      new=""
      marking=sync
    fi
  else
    # No stamp is the first dream in this scope. Everything is new by definition, and the graveyard
    # it would relitigate is empty, so the sync guard has nothing to protect.
    new=$notes
    marking=first
  fi

  out=$(
    printf '# Dream input — %s\n\n' "$scope"
    printf '%s notes in scope, %s in the graveyard.\n' "$(count "$notes")" "$(count "$buried")"
    # `if`, not `case`. Apple ships bash 3.2, whose parser cannot read a case pattern's `)` inside a
    # command substitution, and this whole block is one.
    if [ "$marking" = first ]; then
      printf 'This scope has never been dreamed, so every note is marked **NEW**.\n'
    elif [ "$marking" = sync ]; then
      printf 'More than half this scope changed at once, which reads as a sync rather than as churn. **No note is marked NEW.**\n'
    else
      printf 'Notes changed since the last dream are marked **NEW**. They are the only notes that can justify a resurrection.\n'
    fi

    printf '\n## Facts\n\nGathered mechanically. Nothing here is a verdict.\n'
    printf '\n### Inbound links\n\n`relations` counts whole `## Relations` lines, which a removal deletes. `prose` counts references inside a sentence, which cannot be repaired mechanically.\n\n'
    inbound | join_scope "$notes"
    printf '\n### Pull request state\n\n'
    pr_state "$dir" "$scope"
    printf '\n### Closest pairs\n\nEach of these two notes is the other'"'"'s nearest neighbour by embedding. A candidate to read, not a verdict.\n\n'
    neighbours "$dir"

    printf '\n## The scope\n'
    for f in $notes; do render "$f" "$new"; done

    printf '\n## The graveyard\n'
    if [ -z "$buried" ]; then
      printf '\nEmpty.\n'
    else
      for f in $buried; do render "$f" ""; done
    fi
  )

  # Before the input goes anywhere, so `--apply` can diff against the scope the model actually read.
  rm -rf "$snapshot"
  mkdir -p "$STATE"
  cp -R "$dir" "$snapshot"

  if [ $(( ${#out} / 4 )) -gt "$CEILING" ]; then
    die "$scope assembles to roughly $(( ${#out} / 4 )) tokens, over the $CEILING ceiling"
  fi
  printf '%s\n' "$out"
}


# A `## Relations` line is the whole reference, so removing a note removes the line. A reference
# inside a sentence blocks the removal upstream, which is why nothing here can break one.
inplace() { local f=$1; shift; sed "$@" "$f" > "$f.dream" && mv "$f.dream" "$f"; }

drop_relations() {
  local target=$1 f
  while read -r f; do
    grep -q "^- [a-z_]* \[\[$target\]\]$" "$f" || continue
    echo "- ${f##*/}: removed \`$(grep -m1 "^- [a-z_]* \[\[$target\]\]$" "$f")\`"
    inplace "$f" "/^- [a-z_]* \[\[$target\]\]\$/d"
  done < <(grep -rlF -- "[[$target]]" --include='*.md' "$MEM" 2>/dev/null || true)
}

# A graft keeps the host, so a relation line aimed at the donor is repointed rather than deleted.
# Repointing can produce a duplicate line, or a line where a note links itself, so both go.
retarget_relations() {
  local donor=$1 host=$2 f self
  while read -r f; do
    grep -q "^- [a-z_]* \[\[$donor\]\]$" "$f" || continue
    self=${f##*/}; self=${self%.md}
    echo "- ${f##*/}: repointed \`[[$donor]]\` to \`[[$host]]\`"
    awk -v d="$donor" -v h="$host" -v self="$self" '
      /^- [a-z_]+ \[\[[^]]*\]\]$/ {
        line = $0
        gsub("\\[\\[" d "\\]\\]", "[[" h "]]", line)
        if (line ~ ("\\[\\[" self "\\]\\]$")) next
        if (seen[line]++) next
        print line; next
      }
      { print }
    ' "$f" > "$f.dream" && mv "$f.dream" "$f"
  done < <(grep -rlF -- "[[$donor]]" --include='*.md' "$MEM" 2>/dev/null || true)
}

# The exile clock reads this field and never `mtime`. A fresh sync onto a new machine touches every
# file, which would reset every buried note's clock forever and silently mean nothing is ever exiled.
stamp_buried() {
  awk -v day="$2" 'NR == 1 && $0 == "---" { print; front = 1; next }
    front && $0 == "---" { print "buried: " day; print; front = 0; next }
    { print }' "$1" > "$1.dream" && mv "$1.dream" "$1"
}

# What the dream did, accumulated by apply() and read by journal(). Global rather than passed,
# because ten positional arguments is worse than this.
buried="" back="" gone="" grafted="" shortfalls="" dropped="" relations="" grafts=0

apply() {
  local scope=$1 dir grave stamp snapshot input today cutoff note evidence citation host donor
  local missing line f

  dir=$(scope_dir "$scope")
  [ -n "$dir" ] && [ -d "$dir" ] || die "no such scope: $scope"
  grave="$GRAVEYARD/$scope"
  stamp="$STATE/$scope"
  snapshot="$STATE/$scope.snapshot"
  [ -d "$snapshot" ] || die "FAILED: no snapshot for $scope, so --gather never ran"

  # Three silent failure modes, every one of them exiting 0 with an empty result. A dream that
  # produced nothing because the mechanism broke must not read as a dream that found nothing.
  input=$(cat)
  [ -n "$input" ] || die "FAILED: the dreamer emitted nothing"
  printf '%s' "$input" | jq -e 'has("bury") and has("resurrect") and has("graft")' >/dev/null 2>&1 ||
    die "FAILED: the dreamer's output is not a dream verdict"

  today=$(date +%F)
  cutoff=$(date -v-14d +%F 2>/dev/null || date -d '14 days ago' +%F)
  mkdir -p "$grave"

  while IFS=$'\t' read -r note citation; do
    [ -n "$note" ] || continue
    if [ ! -f "$dir/$note.md" ] || ! grep -Fq -- "$citation" "$dir/$note.md"; then
      drop "bury \`$note\`: no note by that name, or the citation is not in it"
      continue
    fi
    note_relations "$(drop_relations "$note")"
    stamp_buried "$dir/$note.md" "$today"
    mv "$dir/$note.md" "$grave/$note.md"
    buried="$buried $note"
  done < <(printf '%s' "$input" | jq -r '.bury[]? | [.note, .citation] | @tsv')

  while IFS=$'\t' read -r note evidence citation; do
    [ -n "$note" ] || continue
    if [ ! -f "$grave/$note.md" ] || [ ! -f "$dir/$evidence.md" ] ||
       ! grep -Fq -- "$citation" "$dir/$evidence.md"; then
      drop "resurrect \`$note\`: no buried note by that name, or the citation is not in \`$evidence\`"
      continue
    fi
    inplace "$grave/$note.md" '/^buried: /d'
    mv "$grave/$note.md" "$dir/$note.md"
    back="$back $note"
  done < <(printf '%s' "$input" | jq -r '.resurrect[]? | [.note, .evidence, .citation] | @tsv')

  while IFS=$'\t' read -r host donor citation; do
    [ -n "$host" ] || continue
    if [ "$grafts" -ge 3 ]; then
      drop "graft \`$donor\` into \`$host\`: over the three-per-dream cap"
      continue
    fi
    # Three greps, and the third is what proves the model actually merged. The host is checked
    # against its snapshot, because by now the model has already rewritten the live one.
    if [ ! -f "$dir/$donor.md" ] || [ ! -f "$dir/$host.md" ] || [ ! -f "$snapshot/$host.md" ] ||
       ! grep -Fq -- "$citation" "$dir/$donor.md" ||
       grep -Fq -- "$citation" "$snapshot/$host.md" ||
       ! grep -Fq -- "$citation" "$dir/$host.md"; then
      drop "graft \`$donor\` into \`$host\`: the citation is not a donor claim the host now holds"
      continue
    fi
    grafts=$((grafts + 1))
    note_relations "$(retarget_relations "$donor" "$host")"
    grafted="$grafted ${host}←${donor}"
    # A legitimate graft sometimes merges two observations into one better line, so a shortfall must
    # not block. Deleting the donor anyway would remove the recovery window, so it must not be
    # advisory either. Burying the donor is the middle, and a donor with a real shortfall does hold
    # something the host lacks, so it belongs in the pool the resurrection signal reads.
    missing=$(grep '^- \[' "$dir/$donor.md" | while read -r line; do
                grep -Fq -- "$line" "$dir/$host.md" || printf '  - `%s`\n' "$line"; done)
    if [ -n "$missing" ]; then
      stamp_buried "$dir/$donor.md" "$today"
      mv "$dir/$donor.md" "$grave/$donor.md"
      shortfalls="$shortfalls
- \`$donor\` was buried rather than removed. Missing from \`$host\`:
$missing"
      buried="$buried $donor"
    else
      rm "$dir/$donor.md"
      gone="$gone $donor"
    fi
  done < <(printf '%s' "$input" | jq -r '.graft[]? | [.host, .donor, .citation] | @tsv')

  # Exile is the one action no model proposes. A clock decides it.
  for f in "$grave"/*.md; do
    [ -f "$f" ] || continue
    line=$(field "$f" buried)
    [ -n "$line" ] && [ "$line" \< "$cutoff" ] || continue
    note=${f##*/}; note=${note%.md}
    note_relations "$(drop_relations "$note")"
    rm "$f"
    gone="$gone $note"
  done

  # Every removal above was a file move the search index still believes in. One project, not all of
  # them, because a bare reindex pays its startup cost per project across the whole store.
  [ -z "$buried$back$gone$grafted" ] || basic-memory reindex -p "$scope" >/dev/null 2>&1 || true

  journal "$scope" "$dir" "$snapshot" "$input"
  rm -rf "$snapshot"
  mkdir -p "$STATE"
  touch "$stamp"
}

drop() { dropped="$dropped
- $1"; }

note_relations() { [ -z "$1" ] || relations="$relations
$1"; }

# Self-report from an unwatched agent that just rewrote your memory is the specific risk, so the
# journal carries the mechanical diff next to the model's own account and one checks the other.
journal() {
  local scope=$1 dir=$2 snapshot=$3 input=$4 diff

  mkdir -p "$DREAMS"
  {
    printf '\n## %s — %s\n\n' "$scope" "$(date +%FT%T%z)"
    if [ -z "$buried$back$gone$grafted$dropped" ]; then
      printf '**Nothing to do.**\n\n'
    else
      printf '**Swept.**\n\n'
    fi
    printf -- '- buried:%s\n' "${buried:- —}"
    printf -- '- resurrected:%s\n' "${back:- —}"
    printf -- '- exiled:%s\n' "${gone:- —}"
    printf -- '- grafted:%s\n' "${grafted:- —}"
    [ -z "$shortfalls" ] || printf '\n### Donors buried on a shortfall\n%s\n' "$shortfalls"
    [ -z "$dropped" ] || printf '\n### Dropped\n%s\n' "$dropped"
    [ -z "$relations" ] || printf '\n### Relation lines\n%s\n' "$relations"
    printf '\n### The dreamer'"'"'s account\n\n%s\n' \
      "$(printf '%s' "$input" | jq -r '.reasoning // "None given."')"
    printf '\n### The diff\n\n'
    diff=$(diff -r -U0 "$snapshot" "$dir" 2>&1 || true)
    if [ -z "$diff" ]; then
      printf 'No file in the scope changed.\n'
    else
      printf '```\n%s\n```\n' "$(printf '%s\n' "$diff" | head -200)"
      [ "$(printf '%s\n' "$diff" | wc -l)" -le 200 ] || printf '\n_Diff truncated at 200 lines._\n'
    fi
  } >> "$DREAMS/journal.md"

  printf 'Dreamed %s. The entry is in %s\n' "$scope" "$DREAMS/journal.md"
}


# Every branch that decides what the dreamer sees, or what its verdict does, checked against a
# fixture vault rather than against the real one. Each one fails silently in production: a
# miscounted prose link unblocks a bury that breaks someone's sentence, a delta that does not
# collapse on a sync relitigates the whole graveyard, and a broken mechanism that exits 0 reads as a
# dream that found nothing.
selfcheck() {
  local fail=0 tmp out got
  check() { # description, expected, actual
    if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: want '$2', got '$3'"; fail=1; fi
  }

  tmp=$(mktemp -d)
  trap "rm -rf '$tmp'" EXIT
  fixture="$tmp/Vault/memory/repos/fixture"
  grave="$tmp/Vault/graveyard/fixture"

  # $HOME is the one knob that moves every path at once, because the personal config file overrides
  # all of them and is itself found relative to $HOME.
  run() { HOME=$tmp bash "$0" "$@"; }
  fresh() {
    rm -rf "$tmp/Vault" "$tmp/.local"
    mkdir -p "$fixture" "$grave"
    printf -- '---\ntitle: Alpha\npermalink: alpha\n---\nA durable fact.\n' > "$fixture/alpha.md"
    printf -- '---\ntitle: Beta\npermalink: beta\n---\nThe rule is stated in [[alpha]], mid-sentence.\n- [fact] The donor claim.\n' > "$fixture/beta.md"
    printf -- '---\ntitle: Gamma\npermalink: gamma\n---\n## Relations\n- related_to [[alpha]]\n' > "$fixture/gamma.md"
    run --gather fixture >/dev/null
  }
  verdict() { # bury/resurrect/graft arrays, as JSON
    printf '{"reasoning":"a fixture","bury":%s,"resurrect":%s,"graft":%s}' "$1" "$2" "$3"
  }

  fresh
  out=$(run --gather fixture)
  check "a relations line and a prose reference count apart" \
    "- alpha: 1 relations, 1 prose" "$(printf '%s\n' "$out" | grep '^- alpha:')"
  check "the first dream marks every note" 3 "$(printf '%s\n' "$out" | grep -c '^### .*NEW')"

  touch "$tmp/.local/state/phylactery/fixture"; touch "$fixture/beta.md"
  check "one changed note is the delta" 1 \
    "$(run --gather fixture | grep -c '^### .*NEW')"

  touch "$fixture"/*.md
  check "a whole-scope touch reads as a sync, not as churn" 0 \
    "$(run --gather fixture | grep -c '^### .*NEW')"

  if HOME=$tmp CEILING=1 bash "$0" --gather fixture >/dev/null 2>&1; then got=0; else got=1; fi
  check "an input over the ceiling refuses" 1 "$got"

  # The three ways --apply must not read an empty result as a quiet success.
  if printf '' | run --apply fixture >/dev/null 2>&1; then got=0; else got=1; fi
  check "no verdict at all fails" 1 "$got"
  if printf 'not json' | run --apply fixture >/dev/null 2>&1; then got=0; else got=1; fi
  check "an unparseable verdict fails" 1 "$got"
  if verdict '[]' '[]' '[]' | run --apply fixture >/dev/null 2>&1; then got=0; else got=1; fi
  check "every array empty is the one quiet pass" 0 "$got"
  check "a quiet pass journals as nothing to do" 1 \
    "$(grep -c 'Nothing to do' "$tmp/Vault/dreams/journal.md")"

  fresh
  verdict '[{"note":"alpha","citation":"A claim nobody wrote."}]' '[]' '[]' |
    run --apply fixture >/dev/null
  check "a citation miss drops the bury" "still here" \
    "$([ -f "$fixture/alpha.md" ] && echo still here || echo gone)"
  check "a dropped proposal reaches the journal" 1 \
    "$(grep -c 'no note by that name' "$tmp/Vault/dreams/journal.md")"

  fresh
  verdict '[{"note":"alpha","citation":"A durable fact."}]' '[]' '[]' |
    run --apply fixture >/dev/null
  check "a cited bury moves the note" "gone here, present in the graveyard" \
    "$([ -f "$fixture/alpha.md" ] && echo still here || echo gone here), $([ -f "$grave/alpha.md" ] && echo present in the graveyard || echo lost)"
  check "burying deletes the relations line aimed at the note" 0 \
    "$(grep -c 'related_to' "$fixture/gamma.md")"
  check "the buried note is stamped for the exile clock" 1 \
    "$(grep -c "^buried: $(date +%F)$" "$grave/alpha.md")"

  # A resurrection needs a note that arrived after the burial, so beta is the evidence.
  run --gather fixture >/dev/null
  verdict '[]' '[{"note":"alpha","evidence":"beta","citation":"The donor claim."}]' '[]' |
    run --apply fixture >/dev/null
  check "a cited resurrection brings the note back" "back, unstamped" \
    "$([ -f "$fixture/alpha.md" ] && echo back || echo missing), $(grep -c '^buried:' "$fixture/alpha.md" | sed 's/^0$/unstamped/')"

  # The graft citation must be a donor claim the host now holds, which is what proves the model
  # really called edit_note rather than only claiming a merge.
  fresh
  verdict '[]' '[]' '[{"host":"alpha","donor":"beta","citation":"- [fact] The donor claim."}]' |
    run --apply fixture >/dev/null
  check "a graft the model never wrote is dropped" "both still here" \
    "$([ -f "$fixture/beta.md" ] && [ -f "$fixture/alpha.md" ] && echo both still here)"

  fresh
  printf -- '- [fact] The donor claim.\n' >> "$fixture/alpha.md"
  verdict '[]' '[]' '[{"host":"alpha","donor":"beta","citation":"- [fact] The donor claim."}]' |
    run --apply fixture >/dev/null
  check "a merged graft removes the donor outright" "gone, not buried" \
    "$([ -f "$fixture/beta.md" ] && echo still here || echo gone), $([ -f "$grave/beta.md" ] && echo buried || echo not buried)"

  fresh
  printf -- '- [fact] The donor claim.\n' >> "$fixture/alpha.md"
  printf -- '- [fact] A claim the host never took.\n' >> "$fixture/beta.md"
  verdict '[]' '[]' '[{"host":"alpha","donor":"beta","citation":"- [fact] The donor claim."}]' |
    run --apply fixture >/dev/null
  check "a donor with a shortfall is buried, not removed" buried \
    "$([ -f "$grave/beta.md" ] && echo buried || echo removed)"
  check "the journal names the line the host never took" 1 \
    "$(grep -c 'A claim the host never took' "$tmp/Vault/dreams/journal.md")"

  fresh
  printf -- '---\ntitle: Old\npermalink: old\nburied: 2000-01-01\n---\nLong dead.\n' > "$grave/old.md"
  verdict '[]' '[]' '[]' | run --apply fixture >/dev/null
  check "a note past the exile age is removed" removed \
    "$([ -f "$grave/old.md" ] && echo still buried || echo removed)"

  return $fail
}

case ${1:-} in
  --gather) [ -n "${2:-}" ] || die "usage: dream.sh --gather <scope>"; gather "$2" ;;
  --apply)  [ -n "${2:-}" ] || die "usage: dream.sh --apply <scope>"; apply "$2" ;;
  --check) selfcheck ;;
  *) die "usage: dream.sh --gather <scope> | --apply <scope> | --check" ;;
esac
