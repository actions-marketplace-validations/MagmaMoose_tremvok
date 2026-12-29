#!/usr/bin/env bats
#
# The kubernetes-preview target against a curl stub that holds GitHub's deployments and a
# kubectl stub that plays back the Kustomization one poll at a time. What is pinned here is what
# the end-to-end suite relies on: the success status, with the URL, only once the cluster has
# applied THIS head, a failure with the reason when it never does, and inactive on close.

load helper

SHA=0123456789abcdef0123456789abcdef01234567

setup() {
  setup_common
  export GITHUB_REPOSITORY=org/App
  export GITHUB_API_URL=https://api.example
  export GITHUB_RUN_ID=42
  export AUTH_TOKEN=ghs_test
  export MODE=preview
  export URL_TEMPLATE='https://pr-{number}.{repo}.preview.example'
  export TIMEOUT=60
  export INTERVAL=10
  export SLEEP_BIN=true
  export STATE="${WORK}/state"
  mkdir -p "$STATE"
  echo '[{"id": 11}, {"id": 12}]' >"${STATE}/deployments.json"
  : >"${STATE}/writes.log"
  echo 0 >"${STATE}/polls"
  export EVENT_PATH="${WORK}/event.json"
  event synchronize "" nievah/preview

  stub_script curl <<'STUBEOF'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >>"${STUB_LOG}"
method=GET out="" data="" url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --request) method="$2"; shift 2 ;;
    --output) out="$2"; shift 2 ;;
    --data-binary) data="${2#@}"; shift 2 ;;
    --header|--max-time|--retry|--write-out) shift 2 ;;
    http*) url="$1"; shift ;;
    *) shift ;;
  esac
done
path="${url#"${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/"}"
status=200 body='[]'
case "${method} ${path}" in
  "GET deployments?"*)
    echo "LIST ${path#*\?}" >>"${STATE}/writes.log"
    [ -e "${STATE}/list-forbidden" ] && status=403
    body="$(cat "${STATE}/deployments.json")" ;;
  "POST deployments")
    echo "DEPLOY $(jq -c . "$data")" >>"${STATE}/writes.log"
    status=201 body='{"id": 99}' ;;
  "POST deployments/"*"/statuses")
    id="${path#deployments/}"; id="${id%/statuses}"
    state="$(jq -r .state "$data")"
    echo "STATUS ${id} ${state} $(jq -c '{description, environment_url, auto_inactive}' "$data")" >>"${STATE}/writes.log"
    if [ "$(cat "${STATE}/status-down-${state}" 2>/dev/null)" = yes ]; then status=503 body='{"message":"down"}'
    else status=201 body='{}'; fi ;;
  *) status=404 body='{"message":"Not Found"}' ;;
esac
printf '%s' "$body" >"${out:-/dev/stdout}"
printf '%s' "$status"
STUBEOF

  # Each poll answers with the next ks.N file (the last one repeats); ks.N.err means NotFound.
  stub_script kubectl <<'STUBEOF'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"${STUB_LOG}"
n=$(( $(cat "${STATE}/polls") + 1 ))
echo "$n" >"${STATE}/polls"
while [ "$n" -gt 1 ] && [ ! -e "${STATE}/ks.${n}" ] && [ ! -e "${STATE}/ks.${n}.err" ]; do n=$((n - 1)); done
if [ -e "${STATE}/ks.${n}.err" ]; then cat "${STATE}/ks.${n}.err" >&2; exit 1; fi
cat "${STATE}/ks.${n}"
STUBEOF
}

# event ACTION EVENT-LABEL PR-LABELS...
event() {
  local action="$1" label="$2"
  shift 2
  jq -n --arg a "$action" --arg l "$label" --arg sha "$SHA" --args \
    '{action: $a, pull_request: {number: 7, head: {sha: $sha},
      labels: [$ARGS.positional[] | {name: .}]}}
     + (if $l != "" then {label: {name: $l}} else {} end)' "$@" >"$EVENT_PATH"
}

# ks N STATUS REVISION [MESSAGE]
ks() {
  jq -n --arg s "$2" --arg r "$3" --arg m "${4:-}" \
    '{status: {lastAppliedRevision: $r,
      conditions: [{type: "Ready", status: $s, reason: "Reason", message: $m}]}}' >"${STATE}/ks.$1"
}

writes() { cat "${STATE}/writes.log"; }

@test "the preview is reported only once the cluster has applied this head" {
  echo 'Error from server (NotFound): kustomizations "pv-app-7" not found' >"${STATE}/ks.1.err"
  ks 2 True "sha1:fffffffffffffffffffffffffffffffffffffff0"
  ks 3 False "sha1:${SHA}" "health check failed"
  ks 4 True "sha1:${SHA}"

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -eq 0 ]
  grep -q "kubectl get kustomizations.kustomize.toolkit.fluxcd.io pv-app-7 --namespace previews" "$STUB_LOG"
  [ "$(cat "${STATE}/polls")" -eq 4 ]
  writes | grep -q "\"ref\":\"${SHA}\",\"environment\":\"preview-pr-7\""
  writes | grep -q '"required_contexts":\[\]'
  writes | grep -q "STATUS 99 in_progress"
  # Only the success retires the earlier heads' deployments.
  writes | grep -q 'STATUS 99 in_progress .*"auto_inactive":false'
  writes | grep -q 'STATUS 99 success .*"auto_inactive":true'
  writes | grep -q 'STATUS 99 success .*"environment_url":"https://pr-7.app.preview.example"'
  [ "$(output_value result)" = ready ]
  [ "$(output_value url)" = "https://pr-7.app.preview.example" ]
  [ "$(output_value deployed)" = true ]
  [ "$(output_value version-id)" = "$SHA" ]
}

@test "a preview that never applies this head fails with what the cluster last said" {
  ks 1 True "sha1:fffffffffffffffffffffffffffffffffffffff0"

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -ne 0 ]
  # 60s at 10s a poll: seven polls, then it stops.
  [ "$(cat "${STATE}/polls")" -eq 7 ]
  writes | grep -q "STATUS 99 failure .*not 0123456789ab"
  refute grep -q "success" "${STATE}/writes.log"
  [[ "$output" == *"was not ready within 60s"* ]]
  [ "$(output_value deployed)" = false ]
}

@test "a Ready=False at this head is reported with its message" {
  ks 1 False "sha1:${SHA}" "Deployment/app: 0/1 replicas ready"

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -ne 0 ]
  writes | grep -q 'STATUS 99 failure .*0/1 replicas ready'
}

@test "kubectl that cannot read the cluster says so when the wait ends" {
  echo 'Error from server (Forbidden): kustomizations is forbidden' >"${STATE}/ks.1.err"

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -ne 0 ]
  writes | grep -q 'STATUS 99 failure .*Forbidden'
}

@test "a success GitHub does not take fails the run: nothing would test the preview" {
  ks 1 True "sha1:${SHA}"
  echo yes >"${STATE}/status-down-success"

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -ne 0 ]
  [[ "$output" == *"GitHub was not told"* ]]
}

@test "closing marks every preview deployment inactive and touches no cluster" {
  event closed "" nievah/preview

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -eq 0 ]
  writes | grep -q "LIST environment=preview-pr-7"
  writes | grep -q "STATUS 11 inactive"
  writes | grep -q "STATUS 12 inactive"
  refute grep -q kubectl "$STUB_LOG"
  [ "$(output_value result)" = torn-down ]
}

@test "closing a pull request that never had the label touches nothing" {
  event closed "" bug

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -eq 0 ]
  [ "$(output_value result)" = ignored ]
  refute grep -q curl "$STUB_LOG"
}

@test "a deployment list GitHub refuses on close only warns: the cluster tears down" {
  event closed "" nievah/preview
  echo '{"message": "Resource not accessible by integration"}' >"${STATE}/deployments.json"
  touch "${STATE}/list-forbidden"

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -eq 0 ]
  [[ "$output" == *"could not list"* ]]
  [ "$(output_value result)" = torn-down ]
}

@test "taking the preview label off tears down; another label does nothing" {
  event unlabeled nievah/preview
  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"
  [ "$status" -eq 0 ]
  [ "$(output_value result)" = torn-down ]

  : >"${STATE}/writes.log"
  : >"$GITHUB_OUTPUT"
  event unlabeled bug nievah/preview
  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"
  [ "$status" -eq 0 ]
  [ "$(output_value result)" = ignored ]
  [ ! -s "${STATE}/writes.log" ]
}

@test "a pull request without the label has no preview and no deployment" {
  event synchronize "" bug

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -eq 0 ]
  [ "$(output_value result)" = ignored ]
  refute grep -q curl "$STUB_LOG"
  refute grep -q kubectl "$STUB_LOG"
}

@test "another label going on does not open a second deployment" {
  event labeled bug nievah/preview bug

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -eq 0 ]
  [ "$(output_value result)" = ignored ]
  refute grep -q curl "$STUB_LOG"
}

@test "a dry run plans without calling GitHub or the cluster" {
  export DRY_RUN=true

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -eq 0 ]
  [ "$(output_value result)" = planned ]
  refute grep -q curl "$STUB_LOG"
  refute grep -q kubectl "$STUB_LOG"
}

@test "the label, the Kustomization and the URL can be set" {
  export LABEL=deploy/preview KUSTOMIZATION='flux-system/{repo}-pr-{number}'
  event labeled deploy/preview deploy/preview
  ks 1 True "main@sha1:${SHA}"

  run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"

  [ "$status" -eq 0 ]
  grep -q "kustomizations.kustomize.toolkit.fluxcd.io app-pr-7 --namespace flux-system" "$STUB_LOG"
}

@test "refuses a run that is not a pull request preview, or a malformed setting" {
  MODE=deploy run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"mode: preview"* ]]

  KUSTOMIZATION='just-a-name' run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"<namespace>/<name>"* ]]

  URL_TEMPLATE='pr-{number}.example' run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"
  [ "$status" -ne 0 ]

  TIMEOUT=5 run bash "${SCRIPTS}/deploy-kubernetes-preview.sh"
  [ "$status" -ne 0 ]
  refute grep -q curl "$STUB_LOG"
}
