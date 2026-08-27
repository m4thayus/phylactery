#!/bin/bash
# SessionStart hook: prints an index of Basic Memory note titles for the scopes in play.
#
# Titles and permalinks only, never bodies. This is the store's shape — what exists and, by
# omission, what does not. Relevance is recall.sh's job, on UserPromptSubmit.
#
# Reads the markdown rather than asking the basic-memory CLI, for two reasons: the CLI has no verb
# that lists a project's notes, and its one search verb costs 2.3s per project against a 5s hook
# timeout. The markdown is the source of truth here, so it also cannot be stale.

. "$(dirname "${BASH_SOURCE[0]}")/inhabit.sh"

# The subagent has no `CLAUDE_PLUGIN_ROOT`, which is a hook process variable, so the path to
# dream.sh travels in the dispatch instruction instead. `cd` is silenced because a set CDPATH makes
# it print where it landed.
HOOKS=$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)

# The dream's gate. A hook cannot call the Task tool, so the most this can do is say a scope is
# tired and let the model dispatch. That is the same reliability class as learn.sh, which works.
TIREDNESS=5      # new or changed notes in a scope before it is worth dreaming
COOLDOWN=86400   # seconds. The first session of the day in a scope dreams it and the rest do not
LIVENESS=777600  # seconds. Three times the cooldown, past which a churning scope gets said out loud

[ -t 0 ] || HOOK_CWD=$(jq -r '.cwd // ""' 2>/dev/null)

# ponytail: a note with no `title:` line is omitted. See --check below.
list_scope() {
  local dir body count
  dir=$(scope_dir "$1")
  [ -d "$dir" ] || return
  body=$(grep -m1 -H '^title: ' "$dir"/*.md 2>/dev/null |
    sed -e 's|.*/||' -e 's|\.md:title: | — |' -e 's|^|- |' | sort)
  [ -n "$body" ] || return
  count=$(printf '%s\n' "$body" | wc -l | tr -d ' ')
  printf '\n**%s** — %s notes\n%s\n' "$1" "$count" "$body"
}

# Two invariants the index cannot survive without, checked against the vault rather than against
# this script. Both fail silently in production: a note with no `title:` is dropped from a list the
# header calls complete, and a permalink that diverges from its filename makes the index print an
# identifier that resolves nowhere. Notes get written constantly, so these keep earning.
if [ "$1" = --check ]; then
  fail=0
  check() { # description, expected, actual
    if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: want '$2', got '$3'"; fail=1; fi
  }
  check "every note has a title" "" "$(find "$MEM" -name '*.md' -exec grep -Lm1 '^title: ' {} +)"
  check "permalink matches filename" "" \
    "$(find "$MEM" -name '*.md' | while read -r f; do
         p=$(sed -n 's/^permalink: *//p' "$f" | head -1)
         b=${f##*/}; [ -n "$p" ] && [ "$p" != "${b%.md}" ] && echo "$f"
       done)"
  exit $fail
fi

scopes=$(scopes_here)

cat <<'HEADER'
# Basic Memory index

Every note in the scopes below, by permalink and title. This is the store's shape, not its
contents — relevant notes arrive on their own when you ask something they answer.

**This index is the complete list.** A fact that is not named here is not in the store, so write it
rather than searching for it.

**Writes go through `write_note` or `edit_note`, never `Edit` or `Write`.** The file tools work on
these paths and leave the search index stale, which takes a `basic-memory reindex` you have to
remember. Reads are safe by any means.
HEADER

for s in $scopes; do list_scope "$s"; done

# Silence would be indistinguishable from a broken hook, and reading absence as "there is nothing
# here" is the failure this whole mechanism exists to fix.
[ -n "$(repo_here)" ] ||
  printf '\nNo repo scope matches this working directory, so only the cross-cutting scopes load.\n'

# Seconds since the file was last written. `find -newermt` would say this in one call and is not
# portable, so the two `stat` dialects are cheaper than the temp file the alternative needs.
age_of() {
  local when
  when=$(stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null) || return 1
  echo $(( $(date +%s) - when ))
}

# Notes new or changed since this scope last dreamed. The state file's mtime is the whole record, so
# a scope that has never dreamed counts every note it has.
churn() {
  if [ -f "$2" ]; then
    find "$1" -maxdepth 1 -name '*.md' -newer "$2" | wc -l | tr -d ' '
  else
    find "$1" -maxdepth 1 -name '*.md' | wc -l | tr -d ' '
  fi
}

tired="" overdue=""
for s in $scopes; do
  dir=$(scope_dir "$s")
  [ -d "$dir" ] || continue
  stamp="$STATE/$s"
  [ "$(churn "$dir" "$stamp")" -ge "$TIREDNESS" ] || continue
  if [ ! -f "$stamp" ]; then tired="$tired $s"; continue; fi
  age=$(age_of "$stamp") || continue
  [ "$age" -lt "$LIVENESS" ] || overdue="$overdue $s ($((age / 86400)) days)"
  [ "$age" -lt "$COOLDOWN" ] || tired="$tired $s"
done

if [ -n "$tired" ]; then
  cat <<DREAM

## Tired scopes:$tired

**Dispatch the \`dreamer\` agent for each scope named above, in the background, then carry on with
what you were asked.** One dispatch per scope. Its prompt gives that scope name and this path:

    $HOOKS/dream.sh

Do not wait for it. Do not report it. It consolidates the store while you work, and it writes its
own record.
DREAM
fi

[ -z "$overdue" ] ||
  printf '\nChurning without a dream, which means the dispatch above is not happening:%s\n' "$overdue"

# The buried list is where a bad call gets noticed while the evidence is still fresh, so this is read
# in the morning rather than watched at night. Summary lines only — the diff stays in the journal.
if [ -f "$DREAMS/journal.md" ]; then
  cutoff=$(date -v-24H +%FT%T 2>/dev/null || date -d '24 hours ago' +%FT%T)
  recent=$(awk -v cutoff="$cutoff" '
    /^## .+ — [0-9]/ { split($0, part, "— "); show = (part[2] >= cutoff) }
    show && /^(## |\*\*|- buried:|- resurrected:|- exiled:|- grafted:)/ { print }
  ' "$DREAMS/journal.md")
  [ -z "$recent" ] || printf '\n# Dreams in the last day\n%s\n' "$recent"
fi
