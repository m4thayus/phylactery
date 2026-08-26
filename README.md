# phylactery

An agent forgets everything when the session ends. This gives it a memory that outlives the session,
and a pass that prunes the memory so it stays worth reading.

The store is [Basic Memory](https://basicmemory.com) — plain Markdown notes on disk, reachable over
MCP. Three hooks wrap it. One prints what the store holds at session start, one retrieves the notes
that match each message, and one asks the model whether the turn taught it anything durable.

## The name

A phylactery is the vessel that holds a soul outside the body it came from. The memory survives the
session the way the soul survives the body, so the word names the container rather than the contents.
It is the fantasy sense, not the Jewish ritual object that shares the English word.

## What ships

| hook | fires on | what it does |
| --- | --- | --- |
| `wake.sh` | SessionStart | Prints every note title in the scopes in play. Titles only, never bodies. |
| `recall.sh` | UserPromptSubmit | Hybrid-searches the message and injects the top note per scope. |
| `learn.sh` | UserPromptSubmit | Asks the model whether the turn taught it a durable fact. |
| `inhabit.sh` | sourced | Shared scope routing. Every hook has to agree on which scope a directory is in. |

### Scopes

A scope is one Basic Memory project. Notes route by subject, not by where the session happened to
run.

- **Cross-cutting scopes** load in every session. You name them in config.
- **A repo scope** loads when the working directory sits inside a repo the store already knows. The
  scope names come from the directories under `memory/repos`, so a new repo scope needs no code edit.

## The dream

Nothing closes a note whose reason for existing has ended. `learn.sh` writes correctly and nothing
sweeps, so a note about a merged pull request stays in the index forever. The dream is that sweep.

**Not built yet.** The vocabulary below is settled, and the words are the interface — the journal and
the agent definition both assume them.

### The four verbs

| verb | what it does | why the word |
| --- | --- | --- |
| **bury** | Moves a note out of the store, into `graveyard/<scope>/`. | Reversible. A buried note is gone from every reader but still on disk. |
| **resurrect** | Moves a buried note back into its scope. | A later note that re-derives what a buried note said proves the burial was wrong. |
| **exile** | Deletes a buried note for good, after 14 days. | The only irreversible action, and a clock decides it rather than a model. |
| **graft** | Merges one note into another and removes the source. | Directional. A fold reads as symmetric, so it leaves open which note survives. |

### The two graft roles

- **Host** — the note that survives. Keeps its permalink and its title.
- **Donor** — the note whose content is taken. Removed once the host holds it.

The roles exist because permalink stability is the stake. Inbound links point at a permalink, so the
better-linked note has to be the survivor.

## Install

```bash
claude
/plugin marketplace add m4thayus/phylactery
/plugin install phylactery@phylactery
```

The plugin declares its own hooks, so nothing goes in `settings.json`.

## Config

Every personal value lives in one optional file. Without it the hooks read whatever repo scopes they
find and claim nothing about the rest.

```bash
# ~/.config/phylactery/config.sh
MEM="$HOME/Vault/memory"        # the store's root directory
ALWAYS="personal work"          # cross-cutting scopes, space-separated
HUMAN="Ada"                     # your name, for the capture prompt's wording
HOME_SCOPE="dotfiles"           # scope owning $HOME, for a dotfiles repo whose work tree is $HOME
STATS_EXCLUDE=""                # a project directory whose writes are maintenance, not signal
```

## Checks

```bash
bash hooks/wake.sh --check      # asserts the two vault invariants the index needs
bash hooks/learn.sh --stats     # sessions, turns and note writes per day
```

`--check` catches the two failures that are silent in production. A note with no `title:` drops out
of a list the index header calls complete. A permalink that diverges from its filename makes the
index print an identifier that resolves nowhere.

## Dependencies

- `jq` — every hook parses its payload with it.
- The `basic-memory` CLI — `recall.sh` searches through it.

The dream will add the `claude` CLI and `ollama` with `nomic-embed-text`.
