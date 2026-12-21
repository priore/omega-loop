#!/usr/bin/env bash
# snapshot.sh — commits the working tree (tracked + untracked, not ignored) to refs/omega/wip, so work survives a dead session.
# Uses a temporary index and commit-tree: the branch, HEAD, the real index and the files are untouched; no hook runs.
# Only two snapshots stay reachable: refs/omega/wip (latest) and refs/omega/wip-prev (the one before), so git gc can prune the rest.
# A tree equal to the latest snapshot's is not saved again (a repeated call never pushes the good snapshot out).
# New files that look like secrets (dotenv files, keys, credentials...) are left out. Prints the snapshot commit. Run from the repo root.
set -eu
# no repository hook may run: add and rm write an index (post-index-change), update-ref runs reference-transaction
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null
unset GIT_LITERAL_PATHSPECS  # the secret filter below needs glob pathspecs
TOP=$(git rev-parse --show-toplevel); cd "$TOP"  # paths and pathspecs below are relative to the repo root; aborts outside a work tree
export GIT_AUTHOR_NAME=omega GIT_AUTHOR_EMAIL=omega@localhost GIT_COMMITTER_NAME=omega GIT_COMMITTER_EMAIL=omega@localhost  # commit-tree needs an identity
GD=$(git rev-parse --absolute-git-dir)
T=$(mktemp "$GD/omega-wip-index.XXXXXX"); trap 'rm -f "$T"' EXIT; rm -f "$T"
export GIT_INDEX_FILE="$T"
PARENT=$(git rev-parse -q --verify HEAD || true)
# start from the real index: its stat cache spares rehashing every tracked file (and running clean filters on them)
if [ -f "$GD/index" ]; then cp "$GD/index" "$T"; elif [ -n "$PARENT" ]; then git read-tree "$PARENT"; fi
git -c core.fsmonitor=false add -A
# a secret-looking file that is new (not in HEAD) never goes into the snapshot
SECRET=(':(glob)**/.env*' ':(glob)**/*.pem' ':(glob)**/*.key' ':(glob)**/*.p8' ':(glob)**/*.p12' ':(glob)**/*.pfx' ':(glob)**/id_rsa*' ':(glob)**/id_ed25519*' ':(glob)**/.netrc' ':(glob)**/.pgpass' ':(glob)**/credentials*' ':(glob)**/secrets.*')
LIST="$T.new"; trap 'rm -f "$T" "$LIST"' EXIT
git diff-index --cached --name-only --diff-filter=A -z "${PARENT:-$(git hash-object -t tree /dev/null)}" -- "${SECRET[@]}" >"$LIST"  # a failure aborts here
while IFS= read -r -d '' f; do GIT_LITERAL_PATHSPECS=1 git rm --cached -q --ignore-unmatch -- "$f"
done <"$LIST"
TREE=$(git write-tree)
for _ in 1 2 3 4 5; do
  PREV=$(git rev-parse -q --verify refs/omega/wip || true)
  if [ -n "$PREV" ] && [ "$(git rev-parse "$PREV^{tree}")" = "$TREE" ]; then echo "$PREV"; exit 0; fi
  C=$(git -c commit.gpgsign=false commit-tree "$TREE" ${PARENT:+-p "$PARENT"} -m "omega wip snapshot")
  # compare-and-swap: a concurrent snapshot makes this fail and the loop retry (empty old value = the ref must not exist)
  # both refs move in one transaction
  if { if [ -n "$PREV" ]; then printf 'start\nupdate refs/omega/wip %s %s\nupdate refs/omega/wip-prev %s\ncommit\n' "$C" "$PREV" "$PREV"
       else printf 'start\ncreate refs/omega/wip %s\ncommit\n' "$C"; fi; } | git update-ref --stdin >/dev/null 2>&1; then
    echo "$C"; exit 0
  fi
done
echo "snapshot.sh: refs/omega/wip kept changing, snapshot not saved" >&2; exit 1
