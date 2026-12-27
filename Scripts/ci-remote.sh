#!/bin/bash
# Tests a pushed commit on another Mac over SSH and shows the result on GitHub as commit statuses.
#   ./Scripts/ci-remote.sh [commit]        (default: HEAD)
# The Mac is named once, outside the repository: git config ci.host user@host
#
# Why not a self-hosted GitHub runner: this repository is public, and a pull request from a stranger
# could then run its code on that Mac. Here, only a commit chosen by the owner is ever run.
set -euo pipefail
cd "$(dirname "$0")/.."

host="${CI_HOST:-$(git config ci.host || true)}"
[ -n "$host" ] || { echo "No Mac set: git config ci.host user@host" >&2; exit 64; }
sha=$(git rev-parse --verify "${1:-HEAD}^{commit}")
git fetch -q origin
[ -n "$(git branch -r --contains "$sha")" ] || { echo "$sha is not on GitHub: push it first" >&2; exit 65; }
repo=$(gh repo view --json nameWithOwner -q .nameWithOwner)
url=$(git remote get-url origin | sed -E 's#^git@github.com:#https://github.com/#')

status() { # context state description
  gh api "repos/$repo/statuses/$sha" -f context="$1" -f state="$2" -f description="$3" > /dev/null
}

remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=30 "$host" "$@"; }

names=("CI / macOS" "CI / iOS Simulator")
jobs=(macos ios)
current=""
trap '[ -z "$current" ] || status "$current" error "Interrupted"' EXIT

for name in "${names[@]}"; do status "$name" pending "Waiting"; done

# A fresh worktree for each run; the previous one is removed first, so its logs stay until then.
current="${names[0]}"
remote "bash -s -- '$url' '$sha'" <<'SETUP'
set -euo pipefail
clone="$HOME/ci-markdownviewer" run="$HOME/ci-markdownviewer-run"
[ -d "$clone/.git" ] || git clone -q "$1" "$clone"
cd "$clone"
git fetch -q origin
[ ! -e "$run" ] || git worktree remove --force "$run"
git worktree prune
git worktree add -q --detach "$run" "$2"
SETUP
# These steps, not those of the commit: a commit older than the script can be tested too.
remote 'cat > "$HOME/ci-markdownviewer-run/.ci-steps.sh"' < Scripts/ci.sh

result=0
for i in 0 1; do
  current="${names[$i]}"
  status "$current" pending "Running"
  start=$SECONDS
  if remote "cd ~/ci-markdownviewer-run && PATH=/opt/homebrew/bin:/usr/local/bin:\$PATH bash .ci-steps.sh ${jobs[$i]}"; then
    status "$current" success "Passed in $(( (SECONDS - start) / 60 )) min $(( (SECONDS - start) % 60 )) s"
  else
    status "$current" failure "Failed"
    result=1
  fi
  current=""
done
exit $result
