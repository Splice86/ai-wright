#!/bin/sh
# Isolated task branches for LLM workers.
#
# The controller stays on the integration branch (usually main) and remains free to run
# the program, inspect state and direct work. Each worker gets a branch and a separate
# worktree, so two agents do not share files, builds, runs or .ai-wright state.
#
#   tools/task.sh start "hud selection" "Add range selection and keyboard focus"
#   tools/task.sh list
#   tools/task.sh status hud-selection
#   tools/task.sh check hud-selection love . --spec
#   tools/task.sh finish hud-selection --no-ff   # controller only, after review
#   tools/task.sh remove hud-selection --force
#
# The worker MUST NOT merge, rebase, or switch the controller's worktree. The controller
# owns integration and the final verification.
set -eu

root=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "task.sh: not inside a git repository; initialize git first" >&2
  exit 2
}
repo=$(basename "$root")
base=${TASK_BASE:-$(git -C "$root" symbolic-ref --short HEAD 2>/dev/null || echo main)}
worktrees=${TASK_WORKTREES:-"$(dirname "$root")/${repo}-worktrees"}
tier=${TASK_TIER:-mid}

usage() {
  echo "usage: tools/task.sh start SLUG [DESCRIPTION]"
  echo "       tools/task.sh list"
  echo "       tools/task.sh status SLUG"
  echo "       tools/task.sh check SLUG [command...]"
  echo "       tools/task.sh finish SLUG [--no-ff]"
  echo "       tools/task.sh remove SLUG [--force]"
  echo "  TASK_BASE       integration branch (default: current branch)"
  echo "  TASK_WORKTREES  worktree parent (default: ../<repo>-worktrees)"
  echo "  TASK_TIER       model tier recorded for the task: large, mid or small (default: mid)"
  exit 2
}

slugify() {
  printf '%s' "$1" | tr '[:upper:] ' '[:lower:]-' | tr -cd 'a-z0-9._-'
}

# The slug for SLUG, or exit 2: empty, or only dots ("." and ".." name the worktree folder or its parent).
slug_of() {
  s=$(slugify "$1")
  case "$s" in
    *[!.]*) printf '%s' "$s" ;;
    *) echo "task.sh: bad slug: '$1' (it needs a letter, digit, - or _)" >&2; exit 2 ;;
  esac
}

branch_of() {
  echo "task/$1"
}

path_of() {
  echo "$worktrees/$1"
}

require_clean_main() {
  if [ -n "$(git -C "$root" status --porcelain)" ]; then
    echo "task.sh: integration worktree is dirty; commit or stash before merging" >&2
    exit 1
  fi
}

case "${1:-}" in
  -h|--help) usage ;;
  start)
    [ $# -ge 2 ] || usage
    case "${tier:-mid}" in large|mid|small) ;; *) echo "task.sh: TASK_TIER must be large, mid or small" >&2; exit 2 ;; esac
    slug=$(slug_of "$2") || exit 2
    branch=$(branch_of "$slug")
    path=$(path_of "$slug")
    if git -C "$root" show-ref --verify --quiet "refs/heads/$branch"; then
      echo "task.sh: branch already exists: $branch" >&2
      exit 1
    fi
    if [ -e "$path" ]; then
      echo "task.sh: worktree path already exists: $path" >&2
      exit 1
    fi
    mkdir -p "$worktrees"
    git -C "$root" worktree add -b "$branch" "$path" HEAD >/dev/null
    echo "task: $slug"
    echo "branch: $branch"
    echo "worktree: $path"
    echo "base: $base"
    echo "tier: $tier"
    echo "description: ${3:-}"
    echo
    echo "Worker rules:"
    echo "  - work only in $path on $branch"
    echo "  - do not merge, rebase, or switch the controller's worktree"
    echo "  - keep $root free for the controller"
    echo "  - run the task tests here: tools/task.sh check $slug <command>"
    echo "  - commit your work; report branch, commit, diff and test result"
    ;;

  list)
    git -C "$root" worktree list
    echo
    git -C "$root" branch --list 'task/*'
    ;;

  status)
    [ $# -ge 2 ] || usage
    slug=$(slug_of "$2") || exit 2
    branch=$(branch_of "$slug")
    path=$(path_of "$slug")
    if [ ! -d "$path" ]; then echo "task.sh: no worktree for $slug" >&2; exit 1; fi
    echo "branch: $branch"
    echo "worktree: $path"
    echo "base: $base"
    echo
    git -C "$path" status --short --branch
    echo
    echo "diff against $base:"
    git -C "$path" diff --stat "$base"...HEAD
    ;;

  check)
    [ $# -ge 2 ] || usage
    slug=$(slug_of "$2") || exit 2
    path=$(path_of "$slug")
    shift 2
    if [ ! -d "$path" ]; then echo "task.sh: no worktree for $slug" >&2; exit 1; fi
    echo "check: $path"
    ( cd "$path" && git diff --check )
    if [ $# -gt 0 ]; then
      ( cd "$path" && "$@" )
    else
      echo "no command supplied; supply one, e.g. tools/task.sh check $slug love . --spec"
    fi
    ;;

  finish)
    [ $# -ge 2 ] || usage
    slug=$(slug_of "$2") || exit 2
    shift 2
    branch=$(branch_of "$slug")
    path=$(path_of "$slug")
    [ -d "$path" ] || { echo "task.sh: no worktree for $slug" >&2; exit 1; }
    if [ -n "$(git -C "$path" status --porcelain)" ]; then
      echo "task.sh: worker worktree is dirty; the worker must commit first" >&2
      exit 1
    fi
    require_clean_main
    echo "merging $branch into $base"
    ( cd "$root" && git checkout "$base" && git merge "$@" "$branch" )
    echo
    echo "next: run the program/tests in $root, inspect state + screenshot, then:"
    echo "  tools/task.sh remove $slug"
    ;;

  remove)
    [ $# -ge 2 ] || usage
    slug=$(slug_of "$2") || exit 2
    shift 2
    path=$(path_of "$slug")
    branch=$(branch_of "$slug")
    if [ -d "$path" ]; then
      git -C "$root" worktree remove "$@" "$path"
    fi
    echo "removed worktree for $slug; branch $branch left for audit"
    ;;

  *) usage ;;
esac
