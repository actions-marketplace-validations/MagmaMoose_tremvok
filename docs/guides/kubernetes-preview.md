# Report a Kubernetes preview on the pull request

<!-- sources: action.yml, scripts/deploy-kubernetes-preview.sh -->

Report a per-pull-request preview that Flux builds on your cluster back to the pull request as a
GitHub deployment, once it runs the pull request's head commit. At the end, labelling a pull
request gives it a preview, and a workflow on `deployment_status` can run your end-to-end suite
against the preview's URL.

The default label, `nievah/preview`, is the one Nievah's change-tests design uses. See
[Tremvok and Nievah](../integrations/nievah.md).

The cluster builds the preview; Tremvok applies nothing. It tells GitHub when the preview is
up, at which commit and where, so a repository's end-to-end suite can run against it
([ADR 0009](https://github.com/MagmaMoose/tremvok/blob/main/.claude/decisions/0009-kubernetes-preview-target.md)).

## The workflow

This is [`examples/kubernetes-preview.yml`](https://github.com/MagmaMoose/tremvok/blob/main/examples/kubernetes-preview.yml):

```yaml
on:
  pull_request:
    types: [opened, reopened, synchronize, labeled, unlabeled, closed]

permissions:
  contents: read
  pull-requests: write

concurrency:
  group: preview-${{ github.event.pull_request.number }}
  cancel-in-progress: true

jobs:
  preview:
    # A runner in the cluster that may `get` Kustomizations in the previews namespace.
    runs-on: ${{ vars.PREVIEW_RUNNER || 'previews' }}
    steps:
      - uses: actions/create-github-app-token@v2
        id: app
        with:
          app-id: ${{ vars.DEPLOY_APP_ID }}
          private-key: ${{ secrets.DEPLOY_APP_PRIVATE_KEY }}
      - uses: MagmaMoose/tremvok@v2
        with:
          target: kubernetes-preview
          # An App token: a deployment status written with GITHUB_TOKEN starts no workflow.
          auth-token: ${{ steps.app.outputs.token }}
          k8s-preview-url: https://pr-{number}.{repo}.preview.example.com
```

## On the cluster

Flux Operator lists the labelled pull requests and makes a preview of each:

```yaml
apiVersion: fluxcd.controlplane.io/v1
kind: ResourceSetInputProvider
metadata:
  name: app
  namespace: previews
spec:
  type: GitHubPullRequest
  url: https://github.com/org/app
  secretRef:
    name: github-auth
  filter:
    labels: ['nievah/preview']
```

A `ResourceSet` over that provider makes, per pull request, a namespace, a `GitRepository`
pinned to `<< inputs.sha >>` and a `Kustomization` named `pv-<repo>-<< inputs.id >>` in
`previews` (or wherever `k8s-preview-kustomization` says). The cluster deletes them when the
label comes off or the pull request closes.

## On the pull request

The run:

- opens a GitHub deployment for the head SHA, environment `preview-pr-<number>`;
- waits for the Kustomization to be `Ready` **with `lastAppliedRevision` naming that SHA**. A
  Kustomization stays Ready for the previous head until Flux picks up a push, and waiting for
  Ready alone would hand the suite the old code;
- marks the deployment `success` with `k8s-preview-url` as its URL. Run the suite on
  `deployment_status` and read `github.event.deployment_status.environment_url`;
- fails, with what the cluster last said, if that does not happen within `k8s-preview-timeout`
  (900 seconds by default).

Closing the pull request or taking the label off marks its deployments inactive. A pull request
without the label is ignored, so the workflow can run on every pull request.

| Input | Default | |
|---|---|---|
| `k8s-preview-url` | (required) | The preview's URL. `{repo}` is the repository's name in lower case, `{number}` the pull request's. |
| `k8s-preview-kustomization` | `previews/pv-{repo}-{number}` | `<namespace>/<name>` of the Kustomization the ResourceSet makes. |
| `k8s-preview-label` | `nievah/preview` | The label the input provider filters on. |
| `k8s-preview-timeout` | `900` | Seconds to wait for the preview at the head SHA. |
| `k8s-preview-interval` | `10` | Seconds between two reads of the Kustomization. |

**`auth-token` must be an App token with `deployments: write`.** A deployment status written
with GITHUB_TOKEN starts no workflow, so the suite would never run. **The runner needs `get` on
Kustomizations** in that namespace and nothing else: a runner set in the cluster that reaches
the preview namespaces only. A pull request from a fork is skipped like every fork run.
