#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf '%s\n' 'Usage: fork-sync.sh [--strategy merge|rebase] [--ref <ref> | --latest-release] [--dry-run] [--no-push] [--verify]'
}

fail() {
  printf 'fork-sync: %s\n' "$*" >&2
  exit 1
}

strategy=merge
target_ref=upstream/main
explicit_ref=false
latest_release=false
dry_run=false
push_main=true
verify=false

while (($#)); do
  case "$1" in
    --strategy) (($# >= 2)) || fail '--strategy requires merge or rebase'
      strategy=$2; shift ;;
    --ref) (($# >= 2)) && [[ -n "$2" ]] || fail '--ref requires a ref'
      target_ref=$2; explicit_ref=true; shift ;;
    --latest-release) latest_release=true ;;
    --dry-run) dry_run=true ;;
    --no-push) push_main=false ;;
    --verify) verify=true ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; fail "unknown option '$1'" ;;
  esac
  shift
done

case "$strategy" in
  merge|rebase) ;;
  *) fail "unsupported strategy '$strategy'" ;;
esac
if $latest_release && $explicit_ref; then
  fail 'choose either --ref or --latest-release'
fi

repo_root=$(git rev-parse --show-toplevel)
cd -- "$repo_root"
git show-ref --verify --quiet refs/heads/custom || fail 'local branch custom is missing'
git show-ref --verify --quiet refs/heads/main || fail 'local branch main is missing'

remote_commit() {
  local ref=$1
  git check-ref-format "$ref" || return 1
  git ls-remote --exit-code upstream "$ref" "$ref^{}" |
    awk -v ref="$ref" '$2 == ref { oid = $1 } $2 == ref "^{}" { peeled = $1 }
      END { if (peeled) print peeled; else if (oid) print oid; else exit 1 }'
}

if ! $dry_run; then
  worktree_status=$(git status --porcelain)
  [[ -z "$worktree_status" ]] || fail 'working tree is dirty; commit or stash your changes'
  for state in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-apply rebase-merge sequencer; do
    [[ ! -e "$(git rev-parse --git-path "$state")" ]] || fail 'finish or abort the Git operation in progress'
  done
  git fetch --quiet upstream --tags
fi

if $latest_release; then
  release=$(git ls-remote --tags --refs --sort=-version:refname upstream 'refs/tags/v*' |
    awk '$2 ~ /^refs\/tags\/v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/ && !found {
      print $1, $2; found = 1
    }') || fail 'could not list upstream release tags'
  [[ -n "$release" ]] || fail 'no upstream stable vMAJOR.MINOR.PATCH tag found'
  read -r release_oid target_ref <<< "$release"
  if ! $dry_run; then
    [[ "$(git rev-parse --verify "$target_ref")" == "$release_oid" ]] ||
      fail 'upstream release tag changed during sync; run again'
  fi
fi

if $dry_run; then
  main_head=$(remote_commit refs/heads/main) || fail 'cannot resolve upstream/main'
  case "$target_ref" in
    upstream/main|refs/remotes/upstream/main) target=$main_head ;;
    upstream/*) target=$(remote_commit "refs/heads/${target_ref#upstream/}") ;;
    refs/remotes/upstream/*) target=$(remote_commit "refs/heads/${target_ref#refs/remotes/upstream/}") ;;
    refs/tags/*) target=$(remote_commit "$target_ref") ;;
    *) target=$(git rev-parse --verify --end-of-options "${target_ref}^{commit}") ;;
  esac
  printf 'Dry run: fast-forward main to upstream/main (%s).\n' "$main_head"
  printf 'Dry run: back up custom and %s %s (%s) into custom.\n' "$strategy" "$target_ref" "$target"
  if $push_main; then printf 'Dry run: would push main to origin.\n'; fi
  if $verify; then printf 'Dry run: would run a frozen pnpm install and typecheck.\n'; fi
  exit 0
fi

target=$(git rev-parse --verify --end-of-options "${target_ref}^{commit}") ||
  fail "cannot resolve '$target_ref' to a commit"
main_head=$(git rev-parse --verify 'refs/remotes/upstream/main^{commit}')
git merge-base --is-ancestor main "$main_head" ||
  fail 'local main cannot fast-forward to upstream/main'

git switch main
git merge --ff-only "$main_head"
if $push_main; then git push origin refs/heads/main:refs/heads/main; fi

git switch custom
backup="fork-backup/$(date -u +%Y%m%d-%H%M%S)"
while git show-ref --verify --quiet "refs/tags/$backup"; do
  sleep 1
  backup="fork-backup/$(date -u +%Y%m%d-%H%M%S)"
done
git tag "$backup" refs/heads/custom
printf 'Backup: %s\nTarget: %s (%s)\n' "$backup" "$target_ref" "$target"

case "$strategy" in
  merge) strategy_args=(--no-edit) ;;
  rebase) strategy_args=(--rebase-merges) ;;
esac
if ! git "$strategy" "${strategy_args[@]}" "$target"; then
  conflicts=$(git diff --name-only --diff-filter=U)
  if [[ -n "$conflicts" ]]; then
    printf 'Conflicting files:\n%s\n' "$conflicts" >&2
  fi
  printf 'Abort the operation: git %s --abort\n' "$strategy" >&2
  printf 'To restore custom after saving any work to keep: git reset --hard %s\n' "$backup" >&2
  exit 1
fi

if $verify; then "$repo_root/scripts/fork-build-local.sh" --verify; fi
printf 'Synced local custom at %s.\n' "$(git rev-parse HEAD)"
