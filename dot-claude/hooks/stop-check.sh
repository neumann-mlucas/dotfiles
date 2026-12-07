#!/usr/bin/env bash
# shellcheck disable=SC2016  # backticks are literal markdown in messages to Claude
# Stop: run the repo's done-gate (`just check`) before Claude may finish.
# Opt-in per repo: only when a justfile defines `check` and the tree is dirty.
# Failure -> exit 2, output goes back to Claude; second stop attempt is let through.
# ponytail: runs on any dirty tree, including the user's own edits; track
# Claude-touched files if that gets noisy.
set -uo pipefail

input=$(cat)
[[ $(jq -r '.stop_hook_active // false' <<<"$input") == true ]] && exit 0
cd "$(jq -r '.cwd // empty' <<<"$input")" 2>/dev/null || exit 0

recipes=$(just --summary 2>/dev/null | tr ' ' '\n')
rg -qx check <<<"$recipes" || exit 0
[[ -n $(git status --porcelain 2>/dev/null) ]] || exit 0

# run <recipe> <seconds>: fail the stop with the recipe's tail on error.
run() {
  local out
  if ! out=$(timeout "$2" just "$1" 2>&1); then
    printf '`just %s` failed — fix before finishing:\n%s\n' "$1" "$(tail -40 <<<"$out")" >&2
    exit 2
  fi
}

# check-fast first, when the repo has it: fails sooner on lint and fast tests.
if rg -qx check-fast <<<"$recipes"; then run check-fast 300; fi
run check 900
exit 0
