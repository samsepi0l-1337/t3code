#!/usr/bin/env bash
set -euo pipefail

sync_script="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/fork-sync.sh"
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME='Fork sync test' GIT_AUTHOR_EMAIL='fork-sync@example.invalid'
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

fail() {
  printf 'FAIL [%s] %s\n' "$case_name" "$*" >&2
  exit 1
}

equal() {
  [[ "$1" == "$2" ]] || fail "expected '$2', got '$1'"
}

contains() {
  [[ "$1" == *"$2"* ]] || fail "missing '$2' in: $1"
}

commit_file() {
  printf '%s\n' "$3" > "$1/$2"
  git -C "$1" add -- "$2"
  git -C "$1" commit -qm "$3"
}

fixture() {
  case_name=$1
  root="$sandbox/$case_name"
  publisher="$root/publisher"
  checkout="$root/checkout"
  mkdir -p "$root"
  git init -q --bare -b main "$root/upstream.git"
  git init -q --bare -b main "$root/origin.git"
  git init -q -b main "$publisher"
  commit_file "$publisher" base.txt 'initial upstream'
  base=$(git -C "$publisher" rev-parse HEAD)
  git -C "$publisher" push -q "$root/upstream.git" main
  git -C "$publisher" push -q "$root/origin.git" main

  git clone -q "$root/origin.git" "$checkout"
  git -C "$checkout" remote add upstream "$root/upstream.git"
  git -C "$checkout" fetch -q upstream
  git -C "$checkout" switch -qc custom
  commit_file "$checkout" "$2" 'fork change'
  before=$(git -C "$checkout" rev-parse HEAD)
  git -C "$checkout" push -q origin custom
}

advance() {
  commit_file "$publisher" "$1" 'upstream update'
  git -C "$publisher" push -q "$root/upstream.git" main
  upstream_head=$(git -C "$publisher" rev-parse HEAD)
}

run_sync() {
  (cd "$checkout" && bash "$sync_script" "$@")
}

assert_backup() {
  backup=$(git -C "$checkout" tag -l 'fork-backup/*')
  [[ "$backup" =~ ^fork-backup/[0-9]{8}-[0-9]{6}$ ]] || fail "invalid backup tag '$backup'"
  equal "$(git -C "$checkout" rev-parse "$backup")" "$before"
}

snapshot() {
  git -C "$checkout" for-each-ref --format='%(refname) %(objectname)'
  git -C "$checkout" symbolic-ref HEAD
  git -C "$checkout" hash-object .git/index .git/FETCH_HEAD
  git --git-dir="$root/origin.git" show-ref
}

fixture dry-run fork.txt
advance upstream.txt
# Exercise dry-run with both staged and untracked work.
printf 'staged\n' > "$checkout/staged.txt"
git -C "$checkout" add staged.txt
printf 'untracked\n' > "$checkout/untracked.txt"
before_snapshot=$(snapshot)
output=$(run_sync --dry-run 2>&1) || fail "$output"
contains "$output" "$upstream_head"
equal "$(snapshot)" "$before_snapshot"
equal "$(cat "$checkout/staged.txt")" staged
equal "$(cat "$checkout/untracked.txt")" untracked
printf 'PASS dry-run leaves refs, index, worktree and origin unchanged\n'

fixture merge fork.txt
advance upstream.txt
output=$(run_sync 2>&1) || fail "$output"
equal "$(git -C "$checkout" rev-parse main)" "$upstream_head"
equal "$(git --git-dir="$root/origin.git" rev-parse main)" "$upstream_head"
equal "$(git -C "$checkout" rev-parse custom^1)" "$before"
equal "$(git -C "$checkout" rev-parse custom^2)" "$upstream_head"
equal "$(git --git-dir="$root/origin.git" rev-parse custom)" "$before"
assert_backup
printf 'PASS merge advances main locally and on origin, then merges into local custom\n'

fixture rebase fork.txt
advance upstream.txt
output=$(run_sync --strategy rebase --no-push 2>&1) || fail "$output"
equal "$(git -C "$checkout" rev-parse custom^)" "$upstream_head"
equal "$(git -C "$checkout" rev-parse main)" "$upstream_head"
equal "$(git --git-dir="$root/origin.git" rev-parse main)" "$base"
equal "$(cat "$checkout/fork.txt")" 'fork change'
assert_backup
printf 'PASS rebase replays the fork commit and --no-push leaves origin unchanged\n'

fixture latest-release fork.txt
git -C "$publisher" tag v0.1.9 "$base"
advance upstream.txt
release=$upstream_head
git -C "$publisher" tag -am 'stable release' v0.1.14 "$release"
commit_file "$publisher" after-release.txt 'post-release change'
git -C "$publisher" tag v0.1.15-preview.1
git -C "$publisher" push -q "$root/upstream.git" main --tags
git -C "$checkout" tag v99.0.0
output=$(run_sync --latest-release --no-push 2>&1) || fail "$output"
contains "$output" v0.1.14
equal "$(git -C "$checkout" rev-parse custom^2)" "$release"
equal "$(git -C "$checkout" rev-parse main)" "$(git -C "$publisher" rev-parse HEAD)"
printf 'PASS latest release selects stable upstream v0.1.14 ahead of v0.1.9\n'

fixture dirty fork.txt
advance upstream.txt
printf 'user work\n' > "$checkout/untracked.txt"
before_snapshot=$(snapshot)
if output=$(run_sync 2>&1); then fail 'dirty checkout was accepted'; fi
contains "$output" dirty
equal "$(snapshot)" "$before_snapshot"
equal "$(cat "$checkout/untracked.txt")" 'user work'
printf 'PASS dirty checkout is rejected before any sync side effects\n'

fixture conflict base.txt
advance base.txt
if output=$(run_sync --no-push 2>&1); then fail 'conflicting merge succeeded'; fi
assert_backup
contains "$output" base.txt
contains "$output" 'git merge --abort'
contains "$output" "git reset --hard $backup"
equal "$(git -C "$checkout" diff --name-only --diff-filter=U)" base.txt
git -C "$checkout" merge --abort
git -C "$checkout" reset -q --hard "$backup"
equal "$(git -C "$checkout" rev-parse HEAD)" "$before"
equal "$(git -C "$checkout" status --porcelain)" ''
printf 'PASS conflict lists the file and backup, and rollback restores custom\n'

printf '6/6 fork sync cases passed\n'
