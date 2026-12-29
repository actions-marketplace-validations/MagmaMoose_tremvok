#!/usr/bin/env bash
# Who has independently approved this pull request?
#
# "Independently" means: not its author, and counting only each reviewer's most recent decisive
# review — so a later CHANGES_REQUESTED or a dismissal revokes an earlier approval, and a
# COMMENTED review counts for nothing. Getting that wrong in either direction is serious: too
# lenient and a dismissed approval still authorises an apply, too strict and nothing ever
# applies.
#
# Approving does not grant new power. Anyone who can approve can already merge, and merging is
# what applies today — this only moves the apply to *before* the merge, where a failure is
# still cheap to undo.
#
# Prints one login per line. Exit 1 means the review list could not be read, which must never
# be mistaken for "nobody approved": the caller has to fail closed on it.
set -euo pipefail
# shellcheck source=scripts/lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

GITHUB_API_URL="${GITHUB_API_URL:-https://api.github.com}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-}"
AUTH_TOKEN="${AUTH_TOKEN:-${GITHUB_TOKEN:-}}"
PR_NUMBER="${PR_NUMBER:-${1:-}}"
# Optional. Set, an approval counts only when the reviewer's latest decisive review approved
# THIS commit. A dispatched Terragrunt leg sets it: it reads the review its parent run was
# started by from the API, and the run object names the commit but not the review.
APPROVED_COMMIT="${APPROVED_COMMIT:-}"
# Optional, an ISO 8601 UTC time. Set, an approval counts only when it was submitted no more than
# a minute before it: the run a dispatched leg is authorised by names when it started, and an
# approval older than that was not what started it.
APPROVED_SINCE="${APPROVED_SINCE:-}"

tremvok::require GITHUB_REPOSITORY
tremvok::require AUTH_TOKEN "a token with pull-requests: read"
[[ -n "$PR_NUMBER" ]] || tremvok::fail "approval-gate needs a pull-request number"

api() {
  curl --silent --show-error --fail --location --max-time 20 \
    --header "authorization: Bearer ${AUTH_TOKEN}" \
    --header 'accept: application/vnd.github+json' \
    --header 'x-github-api-version: 2022-11-28' \
    "$@"
}

author="$(api "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/pulls/${PR_NUMBER}" | jq -r '.user.login // empty')" \
  || tremvok::fail "could not read pull request #${PR_NUMBER}"
[[ -n "$author" ]] || tremvok::fail "pull request #${PR_NUMBER} has no author; refusing to guess"

reviews="[]"
page=1
while (( page <= 10 )); do
  batch="$(api "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/pulls/${PR_NUMBER}/reviews?per_page=100&page=${page}")" \
    || tremvok::fail "could not read the reviews of #${PR_NUMBER}"
  count="$(jq 'length' <<<"$batch")"
  reviews="$(jq -s 'add' <<<"${reviews}${batch}")"
  (( count == 100 )) || break
  page=$(( page + 1 ))
done

jq -r --arg author "$author" --arg commit "$APPROVED_COMMIT" --arg since "$APPROVED_SINCE" '
  [ .[]
    | select(.user.login != $author)
    | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED") ]
  | sort_by([.user.login, .submitted_at])
  | group_by(.user.login)
  | map(.[-1] | select(.state == "APPROVED") | select($commit == "" or .commit_id == $commit)
      | select($since == "" or ((.submitted_at | fromdateiso8601) >= (($since | fromdateiso8601) - 60)))
      | .user.login)
  | unique | .[]
' <<<"$reviews"
