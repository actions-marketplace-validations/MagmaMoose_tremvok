#!/usr/bin/env bash
# The kubernetes-preview target: tell a pull request when its preview is up, and where.
#
# A fresh preview per pull request on a Flux cluster is made by the cluster, not by this run:
# Flux Operator's ResourceSetInputProvider (type GitHubPullRequest, filtered on a label) lists
# the labelled pull requests, and a ResourceSet stamps out a namespace, a GitRepository pinned to
# the head SHA and a Kustomization for each. It deletes them again when the label comes off or
# the pull request closes. So, as with gitops-pr (ADR 0006), this target applies nothing. What
# the cluster cannot do is tell GitHub, and that is this run's job (ADR 0009):
#
#   opened, reopened, synchronize, labeled (and the PR carries the label)
#       Open a GitHub deployment for the head SHA, wait for the preview's Kustomization to be
#       Ready AT THAT SHA, then mark the deployment a success with the preview's URL. The
#       repository's end-to-end workflow runs on that `deployment_status`.
#   closed, or unlabeled (the preview label)
#       Mark the preview's deployments inactive. The cluster tears the preview down itself.
#   anything else, or a pull request without the label
#       Nothing; `result=ignored`.
#
# READY IS NOT ENOUGH. A Kustomization stays Ready=True for the previous head while Flux has
# not yet picked up the push, and the input provider polls on an interval. Waiting for Ready
# alone would hand the end-to-end suite the OLD code, and it would pass. So the wait also
# requires `status.lastAppliedRevision` to name this head SHA.
#
# A MISSING KUSTOMIZATION IS NOT A FAILURE, until the time runs out: the provider may not have
# polled yet. A Kustomization that is Ready=False is not a failure either until then, because
# Flux retries; its message is what the failure reports if the wait ends there.
#
# Env: EVENT_PATH, GITHUB_API_URL, GITHUB_REPOSITORY, GITHUB_SERVER_URL, GITHUB_RUN_ID,
#      AUTH_TOKEN, MODE, LABEL, KUSTOMIZATION, URL_TEMPLATE, TIMEOUT, INTERVAL, DRY_RUN
# Outputs: result (ready | torn-down | ignored | planned), url, deployed, version-id,
#          environment
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
source "${here}/lib/common.sh"

EVENT_PATH="${EVENT_PATH:-${GITHUB_EVENT_PATH:-}}"
GITHUB_API_URL="${GITHUB_API_URL:-https://api.github.com}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-}"
GITHUB_SERVER_URL="${GITHUB_SERVER_URL:-https://github.com}"
GITHUB_RUN_ID="${GITHUB_RUN_ID:-}"
AUTH_TOKEN="${AUTH_TOKEN:-${GITHUB_TOKEN:-}}"
MODE="${MODE:-preview}"
LABEL="${LABEL:-nievah/preview}"
KUSTOMIZATION="${KUSTOMIZATION:-}"
# Two lines rather than ${KUSTOMIZATION:-...}: the template's own `}` would end the expansion.
[[ -n "$KUSTOMIZATION" ]] || KUSTOMIZATION='previews/pv-{repo}-{number}'
URL_TEMPLATE="${URL_TEMPLATE:-}"
TIMEOUT="${TIMEOUT:-900}"
INTERVAL="${INTERVAL:-10}"
DRY_RUN="${DRY_RUN:-false}"
# Overridable so bats can put a recorder in front of them.
KUBECTL_BIN="${KUBECTL_BIN:-kubectl}"
SLEEP_BIN="${SLEEP_BIN:-sleep}"

[[ "$MODE" == "preview" ]] \
  || tremvok::fail "kubernetes-preview runs on pull_request events (mode: preview); this run is mode: ${MODE}"
tremvok::require GITHUB_REPOSITORY
tremvok::require AUTH_TOKEN "auth-token, a token that may write deployments"
tremvok::require URL_TEMPLATE "k8s-preview-url"
[[ -n "$EVENT_PATH" && -f "$EVENT_PATH" ]] || tremvok::fail "kubernetes-preview: the event payload is missing"
[[ "$TIMEOUT" =~ ^[0-9]+$ && "$TIMEOUT" -ge 30 ]] \
  || tremvok::fail "k8s-preview-timeout must be a whole number of seconds, at least 30; got '${TIMEOUT}'"
[[ "$INTERVAL" =~ ^[0-9]+$ && "$INTERVAL" -ge 1 ]] \
  || tremvok::fail "k8s-preview-interval must be a whole number of seconds, at least 1; got '${INTERVAL}'"

action="$(jq -r '.action // empty' "$EVENT_PATH")"
number="$(jq -r '.pull_request.number // empty' "$EVENT_PATH")"
sha="$(jq -r '.pull_request.head.sha // empty' "$EVENT_PATH")"
event_label="$(jq -r '.label.name // empty' "$EVENT_PATH")"
has_label="$(jq -r --arg l "$LABEL" '[.pull_request.labels[]?.name] | index($l) != null' "$EVENT_PATH")"
[[ -n "$number" && -n "$sha" ]] \
  || tremvok::fail "kubernetes-preview acts on a pull_request event; this one carries no pull request"

repo_name="$(tremvok::slug "${GITHUB_REPOSITORY#*/}")"
fill() {
  local text="$1"
  text="${text//\{repo\}/${repo_name}}"
  text="${text//\{number\}/${number}}"
  printf '%s' "$text"
}

target="$(fill "$KUSTOMIZATION")"
ks_namespace="${target%%/*}"
ks_name="${target#*/}"
[[ "$target" == */* && -n "$ks_namespace" && -n "$ks_name" && "$ks_name" != */* ]] \
  || tremvok::fail "k8s-preview-kustomization must be <namespace>/<name>; got '${target}'"
preview_url="$(fill "$URL_TEMPLATE")"
[[ "$preview_url" =~ ^https?:// ]] || tremvok::fail "k8s-preview-url must be an http(s) URL; got '${preview_url}'"
environment="preview-pr-${number}"

tremvok::set_output environment "$environment"
tremvok::set_output deployed false

API="${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}"
RUN_URL="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# http METHOD URL [BODY]: the status code on stdout, the body in $WORK/response.
http() {
  local code args=()
  if [[ $# -ge 3 ]]; then
    printf '%s' "$3" >"${WORK}/request"
    args=(--header 'content-type: application/json' --data-binary "@${WORK}/request")
  fi
  code="$(curl --silent --show-error --location --retry 2 --max-time 20 \
    --output "${WORK}/response" --write-out '%{http_code}' \
    --header "authorization: Bearer ${AUTH_TOKEN}" \
    --header 'accept: application/vnd.github+json' \
    --header 'x-github-api-version: 2022-11-28' \
    ${args[@]+"${args[@]}"} --request "$1" "$2")" || code=000
  printf '%s' "$code"
}

reason() { jq -r '.message // empty' "${WORK}/response" 2>/dev/null | head -c 300; }

# status ID STATE DESCRIPTION [URL]: one deployment status. A success marks the earlier heads'
# deployments in the environment inactive (GitHub's auto_inactive), so one deployment per pull
# request reads active. A status that cannot be written
# is a warning for every state but the last word on a preview, which the caller decides.
status() {
  local body code
  body="$(jq -n --arg s "$2" --arg d "${3:0:140}" --arg u "${4:-}" --arg l "$RUN_URL" \
    '{state: $s, description: $d, log_url: $l, auto_inactive: ($s == "success")}
     + (if $u != "" then {environment_url: $u} else {} end)')"
  code="$(http POST "${API}/deployments/${1}/statuses" "$body")"
  [[ "$code" == 201 ]] && return 0
  tremvok::warn "could not mark deployment ${1} ${2} (HTTP ${code}): $(reason)"
  return 1
}

# ── teardown: the cluster deletes the preview; GitHub is told it is gone ────────────────────
# A closed pull request still carries its labels; an unlabelled one has already lost the label,
# so that case keys on the event's own. A closed pull request without the label had no preview.
if [[ ( "$action" == "closed" && "$has_label" == true ) || ( "$action" == "unlabeled" && "$event_label" == "$LABEL" ) ]]; then
  if tremvok::is_true "$DRY_RUN"; then
    tremvok::log "dry run: would mark the ${environment} deployments inactive"
    tremvok::set_output result planned
    exit 0
  fi
  code="$(http GET "${API}/deployments?environment=${environment}&per_page=100")"
  ids=""
  if [[ "$code" == 200 ]]; then
    ids="$(jq -r '.[].id' "${WORK}/response")"
  else
    # The cluster does the teardown; a list GitHub refuses leaves a stale link, not a preview.
    tremvok::warn "could not list the ${environment} deployments (HTTP ${code}): $(reason)"
  fi
  failed=0
  for id in $ids; do
    status "$id" inactive "The preview was taken down" || failed=1
  done
  # A status that did not land leaves a dead link on the pull request, not a broken deploy.
  [[ "$failed" == 0 ]] || tremvok::warn "some ${environment} deployments still read active on GitHub"
  tremvok::log "#${number}: the preview is being taken down by the cluster; ${environment} marked inactive"
  tremvok::summary "## Tremvok: preview for #${number} taken down"
  tremvok::set_output result torn-down
  exit 0
fi

case "$action" in
  opened|reopened|synchronize|labeled) ;;
  *)
    tremvok::log "kubernetes-preview: nothing to do on '${action}'"
    tremvok::set_output result ignored
    exit 0
    ;;
esac
if [[ "$has_label" != true ]]; then
  tremvok::log "#${number} does not carry ${LABEL}, so it has no preview"
  tremvok::set_output result ignored
  exit 0
fi
if [[ "$action" == "labeled" && "$event_label" != "$LABEL" ]]; then
  # Another label went on. A synchronize or the preview label's own event covers this head.
  tremvok::log "kubernetes-preview: '${event_label}' is not ${LABEL}; nothing to do"
  tremvok::set_output result ignored
  exit 0
fi

if tremvok::is_true "$DRY_RUN"; then
  tremvok::log "dry run: would wait for Kustomization ${ks_namespace}/${ks_name} at ${sha:0:12} and report ${preview_url}"
  tremvok::set_output result planned
  tremvok::set_output url "$preview_url"
  exit 0
fi

# ── the deployment, then the wait ───────────────────────────────────────────────────────────
#
# required_contexts is empty on purpose: GitHub would otherwise refuse a deployment while the
# head's own checks, this run among them, are still running. transient_environment lets GitHub
# show the environment as gone once it is inactive.
deployment="$(jq -n --arg ref "$sha" --arg e "$environment" --arg d "Preview for #${number}" \
  '{ref: $ref, environment: $e, description: $d, auto_merge: false, required_contexts: [],
    transient_environment: true, production_environment: false}')"
code="$(http POST "${API}/deployments" "$deployment")"
[[ "$code" == 201 ]] || tremvok::fail "could not open a deployment for ${sha:0:12} (HTTP ${code}): $(reason)"
deployment_id="$(jq -r '.id' "${WORK}/response")"
status "$deployment_id" in_progress "Waiting for ${ks_namespace}/${ks_name} at ${sha:0:12}" || true

# Bounded twice: by the clock, and by the number of polls the timeout allows, so a kubectl
# that answers instantly cannot spin and a slow one cannot stretch the wait past the timeout.
deadline=$((SECONDS + TIMEOUT))
polls=$((TIMEOUT / INTERVAL + 1))
last="the Kustomization does not exist yet"
ready=false
while :; do
  if "$KUBECTL_BIN" get kustomizations.kustomize.toolkit.fluxcd.io "$ks_name" \
      --namespace "$ks_namespace" --output json >"${WORK}/ks.json" 2>"${WORK}/ks.err"; then
    revision="$(jq -r '.status.lastAppliedRevision // ""' "${WORK}/ks.json")"
    condition="$(jq -r '[.status.conditions[]? | select(.type == "Ready")][0] // {} | "\(.status // "Unknown")\t\(.reason // "")\t\(.message // "")"' "${WORK}/ks.json")"
    IFS=$'\t' read -r ready_status ready_reason ready_message <<<"$condition" || true
    if [[ "$ready_status" == True && "$revision" == *"$sha"* ]]; then
      ready=true
      break
    fi
    if [[ "$revision" != *"$sha"* ]]; then
      last="it has applied ${revision:-nothing} so far, not ${sha:0:12}"
    else
      last="Ready=${ready_status} (${ready_reason}): ${ready_message}"
    fi
  else
    err="$(head -c 300 "${WORK}/ks.err")"
    # NotFound is expected until the provider polls. Anything else (no permission, no
    # cluster) is reported if the wait ends on it.
    [[ "$err" == *NotFound* || "$err" == *"not found"* ]] || last="kubectl could not read it: ${err}"
  fi
  polls=$((polls - 1))
  if ((SECONDS >= deadline || polls <= 0)); then break; fi
  "$SLEEP_BIN" "$INTERVAL"
done

if [[ "$ready" != true ]]; then
  status "$deployment_id" failure "Not ready in ${TIMEOUT}s: ${last}" || true
  tremvok::summary "## Tremvok: preview for #${number} did not come up"
  tremvok::summary ""
  tremvok::summary "Kustomization \`${ks_namespace}/${ks_name}\` was not ready at \`${sha:0:12}\` within ${TIMEOUT}s: ${last}"
  tremvok::fail "the preview for #${number} was not ready within ${TIMEOUT}s: ${last}"
fi

# The success is what starts the end-to-end suite, so it has to land.
status "$deployment_id" success "Ready at ${sha:0:12}" "$preview_url" \
  || tremvok::fail "the preview is up, but GitHub was not told, so nothing will test it"
tremvok::log "#${number}: preview ready at ${sha:0:12}: ${preview_url}"
tremvok::summary "## Tremvok: preview for #${number} is up"
tremvok::summary ""
tremvok::summary "${preview_url} runs \`${sha:0:12}\`."
tremvok::set_output result ready
tremvok::set_output url "$preview_url"
tremvok::set_output version-id "$sha"
tremvok::set_output deployed true
