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
next=0      # first job without a verdict
locked=""

finish() {
  # An interrupted run leaves nothing behind: no process, no lock, no pending status.
  if [ -n "$locked" ]; then
    remote 'pid=$(cat ~/ci-markdownviewer-run/.ci-pid 2>/dev/null) && kill -TERM -- "-$pid" 2>/dev/null
            rmdir ~/ci-markdownviewer.lock' < /dev/null || true
  fi
  for ((; next < ${#names[@]}; next++)); do status "${names[$next]}" error "Interrupted" || true; done
}

# One run at a time: they share a folder.
remote 'mkdir ~/ci-markdownviewer.lock' < /dev/null 2>/dev/null || {
  echo "$host is unreachable or already testing. After a crash: ssh $host rmdir ci-markdownviewer.lock" >&2
  exit 75
}
locked=1
trap finish EXIT
trap 'exit 130' INT TERM HUP

for name in "${names[@]}"; do status "$name" pending "Waiting"; done

# A fresh worktree for each run; the previous one is removed first, so its logs stay until then.
remote "bash -s -- '$url' '$sha'" <<'SETUP'
set -euo pipefail
clone="$HOME/ci-markdownviewer" run="$HOME/ci-markdownviewer-run"
{
  [ -d "$clone/.git" ] || git clone -q "$1" "$clone"
  cd "$clone"
  git fetch -q origin
  [ ! -e "$run" ] || git worktree remove --force "$run"
  git worktree prune
  git worktree add -q --detach "$run" "$2"
} < /dev/null
SETUP
# These steps, not those of the commit: a commit older than the script can be tested too.
remote 'cat > "$HOME/ci-markdownviewer-run/.ci-steps.sh"' < Scripts/ci.sh

# In its own process group, stopped as a whole after 20 minutes.
run_job() {
  remote "cd ~/ci-markdownviewer-run && [ \"\$(git rev-parse HEAD)\" = $sha ] &&
    PATH=/opt/homebrew/bin:/usr/local/bin:\$PATH perl -e '
      my \$pid = fork; if (!\$pid) { setpgrp; exec @ARGV; exit 127 }
      open my \$f, \">\", \".ci-pid\"; print \$f \$pid; close \$f;
      \$SIG{ALRM} = sub { print \"Stopped after 20 minutes\\n\"; kill \"TERM\", -\$pid; exit 124 };
      alarm 1200; waitpid \$pid, 0; unlink \".ci-pid\"; exit(\$? ? 1 : 0)' bash .ci-steps.sh $1" < /dev/null
}

result=0
while [ $next -lt ${#names[@]} ]; do
  name="${names[$next]}"
  status "$name" pending "Running"
  start=$SECONDS
  if run_job "${jobs[$next]}"; then
    status "$name" success "Passed in $(( (SECONDS - start) / 60 )) min $(( (SECONDS - start) % 60 )) s"
  else
    status "$name" failure "Failed"
    result=1
  fi
  next=$((next + 1))
done
exit $result
