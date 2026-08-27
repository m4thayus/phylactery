# Shared scope routing for the phylactery hooks. Sourced, not run.
#
# Every hook has to agree on which scope a working directory is in. If they disagree, wake lists one
# scope and recall searches another, and nothing reports the mismatch.

# Defaults describe an install that has not been configured yet, so an unconfigured hook reads the
# repo scopes it can find and claims nothing about the rest. Every value below is personal, which is
# why none of them is inline in the scripts that use them.
MEM="$HOME/Vault/memory"
ALWAYS=""
HUMAN="the user"
HOME_SCOPE=""
STATS_EXCLUDE=""

[ -f "$HOME/.config/phylactery/config.sh" ] && . "$HOME/.config/phylactery/config.sh"

# The dream's three directories, derived from the memory root so a configured vault moves all of
# them together. The graveyard and the journal sit outside memory/ so that no Basic Memory project
# can see a buried note. State is machine-local: it records when this machine last dreamed a scope,
# which is not a fact another machine should inherit.
: "${GRAVEYARD:=${MEM%/*}/graveyard}"
: "${DREAMS:=${MEM%/*}/dreams}"
: "${STATE:=${XDG_STATE_HOME:-$HOME/.local/state}/phylactery}"

# Scope directory names under memory/repos are the Basic Memory scope names, so a new repo scope
# needs no edit here.
scope_exists() {
  [ -n "$(find "$MEM/repos" -mindepth 1 -maxdepth 2 -type d -name "$1" -print -quit 2>/dev/null)" ]
}

is_always() {
  # The empty string is in no scope. Without this an empty argument matches any gap in the list.
  [ -n "$1" ] || return 1
  case " $ALWAYS " in *" $1 "*) return 0 ;; esac
  return 1
}

# The repo scope comes from cwd, which is the one thing Basic Memory cannot work out itself.
# Walking up from the deepest directory means the most specific ancestor wins.
repo_scope() {
  local d=$1 n
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    n=${d##*/}
    if scope_exists "$n"; then echo "$n"; return; fi
    d=${d%/*}
  done
  # HOME_SCOPE names the scope that owns $HOME, for a dotfiles repo whose work tree is $HOME. Then
  # $HOME itself or a dot-directory under it is dotfiles work.
  [ -n "$HOME_SCOPE" ] || return
  case "$1" in "$HOME"|"$HOME"/.*) echo "$HOME_SCOPE" ;; esac
}

scope_dir() {
  if is_always "$1"; then echo "$MEM/$1"; return; fi
  find "$MEM/repos" -mindepth 1 -maxdepth 2 -type d -name "$1" -print -quit 2>/dev/null
}

# The repo scope in play, empty when the working directory names none or names one already in the
# cross-cutting set.
#
# The directory comes from the hook payload, and $PWD is only the fallback. $PWD is where the hook
# process happened to start, which agrees with the session today. Preferring the payload keeps them
# agreeing if that stops being true, and a wrong scope fails silently — recall searches the wrong
# store and returns a plausible miss.
repo_here() {
  local repo; repo=$(repo_scope "${HOOK_CWD:-$PWD}")
  is_always "$repo" && repo=""
  echo "$repo"
}

# The scopes in play: the cross-cutting set, plus the repo scope when there is one.
scopes_here() {
  echo "$ALWAYS $(repo_here)"
}
