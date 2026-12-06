#!/usr/bin/env bash
#
# Delete remote branches belonging to merged pull requests.
#
# Routine -bin PRs are deleted on automerge, but manually merged PRs leave
# their head branches behind if GitHub's auto-delete setting is off. Runs
# from the update check job so stale PR branches do not accumulate.
#
# Usage: cleanup-merged-branches.sh
# Env:   GH_TOKEN (contents: write, pull-requests: read), GITHUB_REPOSITORY

set -euo pipefail
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"

require_cmd gh jq git
require_env GH_TOKEN GITHUB_REPOSITORY

default_branch="$(gh repo view "$GITHUB_REPOSITORY" --json defaultBranchRef --jq '.defaultBranchRef.name')"

mapfile -t existing_branches < <(
  git ls-remote --heads origin |
    awk -v def="$default_branch" '{sub("refs/heads/", "", $2); if ($2 != def) print $2}' |
    sort -u
)

if [[ ${#existing_branches[@]} -eq 0 ]]; then
  ok "no non-default branches to check"
  exit 0
fi

mapfile -t open_branches < <(
  gh api --paginate "repos/${GITHUB_REPOSITORY}/pulls?state=open&per_page=100" \
    --jq '.[].head.ref' | sort -u
)

mapfile -t merged_branches < <(
  gh api --paginate "repos/${GITHUB_REPOSITORY}/pulls?state=closed&per_page=100" |
    jq -r --arg repo "$GITHUB_REPOSITORY" \
      '.[] | select(.merged_at != null and .head.repo != null and .head.repo.full_name == $repo) | .head.ref' |
    sort -u
)

# Intersect existing non-default branches with merged PR heads, excluding any
# branch that also backs an open PR.
mapfile -t to_delete < <(
  comm -12 <(printf '%s\n' "${existing_branches[@]}") <(printf '%s\n' "${merged_branches[@]}") |
    comm -23 - <(printf '%s\n' "${open_branches[@]}")
)

if [[ ${#to_delete[@]} -eq 0 ]]; then
  ok "no merged PR branches to delete"
  exit 0
fi

for branch in "${to_delete[@]}"; do
  if gh api -X DELETE "repos/${GITHUB_REPOSITORY}/git/refs/heads/${branch}" >/dev/null; then
    ok "deleted merged branch ${branch}"
  else
    warn "failed to delete branch ${branch}"
  fi
done
