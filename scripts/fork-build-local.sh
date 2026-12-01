#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf '%s\n' 'Usage: fork-build-local.sh [--target dev|build|desktop|dmg | --verify]'
}

fail() {
  printf 'fork-build-local: %s\n' "$*" >&2
  exit 1
}

target=build
case "$#" in
  0) ;;
  1) case "$1" in
    --verify) target=verify ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac ;;
  2) [[ "$1" == --target ]] || fail 'expected --target'
    case "$2" in dev|build|desktop|dmg) target=$2 ;;
      *) fail "unsupported target '$2'" ;;
    esac ;;
  *) usage >&2; exit 2 ;;
esac

repo_root=$(git -C "$(dirname -- "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
cd -- "$repo_root"
command -v node >/dev/null || fail 'Node is required; see package.json engines.node'
expected_node=$(node -p "require('./package.json').engines.node")
actual_node=$(node -p 'process.versions.node')
[[ "$actual_node" == "$expected_node" ]] ||
  fail "package.json requires Node $expected_node; found $actual_node"

package_manager=$(node -p "require('./package.json').packageManager")
[[ "$package_manager" == pnpm@* ]] || fail 'package.json must pin a pnpm version'
expected_pnpm=${package_manager#pnpm@}
expected_pnpm=${expected_pnpm%%+*}
pnpm_cmd=(pnpm)
if [[ "$(pnpm --version 2>/dev/null || true)" != "$expected_pnpm" ]]; then
  command -v corepack >/dev/null || fail "install pnpm $expected_pnpm or make Corepack available"
  pnpm_cmd=(corepack pnpm)
  actual_pnpm=$("${pnpm_cmd[@]}" --version)
  [[ "$actual_pnpm" == "$expected_pnpm" ]] ||
    fail "package.json requires pnpm $expected_pnpm; found $actual_pnpm"
fi

if [[ "$target" == dmg && "$(uname -s)" != Darwin ]]; then
  fail 'the arm64 DMG target requires macOS'
fi

printf 'Node %s | pnpm %s\n' "$actual_node" "$expected_pnpm"
printf '%s\n' 'Build and development outputs stay in this checkout. The installed T3 Code Beta app is left untouched.'
"${pnpm_cmd[@]}" install --frozen-lockfile

case "$target" in
  verify) exec "${pnpm_cmd[@]}" run typecheck ;;
  build) exec "${pnpm_cmd[@]}" run build ;;
  desktop) exec "${pnpm_cmd[@]}" run build:desktop ;;
  dmg) exec "${pnpm_cmd[@]}" run dist:desktop:dmg:arm64 --output-dir "$repo_root/release" --no-signed ;;
  dev)
    [[ ! -L .t3 && ! -L .t3/fork-dev && ! -L .t3/fork-dev/userdata ]] ||
      fail 'local development state directories must be inside this checkout'
    exec "${pnpm_cmd[@]}" run dev --home-dir "$(pwd -P)/.t3/fork-dev" --no-seed
    ;;
esac
