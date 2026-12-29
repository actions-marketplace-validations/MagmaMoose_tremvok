# 9. A per-pull-request preview on Kubernetes is the cluster's to build and Tremvok's to report

**Status:** accepted · **Date:** 2026-12-20

## Context

Nievah's tests with every change (MagmaMoose/nievah ADR-0044, tier 2) need a fresh preview of
each pull request that changes a user flow, on a k3s cluster run by Flux, for the repository's
Playwright suite to run against. 0007 settles fixed preview slots claimed by label; a slot per
pull request is a different shape, and Tremvok had no Kubernetes target (#91).

Flux Operator already builds one: a `ResourceSetInputProvider` of type `GitHubPullRequest`,
filtered on a label with no `limit`, lists the labelled pull requests, and a `ResourceSet`
stamps out, per pull request, a namespace, a `GitRepository` pinned to the head SHA and a
`Kustomization`, and deletes them when the label comes off or the pull request closes. What it
does not do is tell GitHub: nothing on the pull request says the preview is up, at which commit,
or where, and nothing starts the end-to-end suite.

## Options considered

- **Tremvok applies the preview itself** (kubectl or helm from the runner). Rejected: the runner
  would need write access to the cluster, the namespace would outlive a cancelled run, and Flux
  would be fighting a second writer. 0006 already says a GitOps target applies nothing.
- **The suite polls the cluster itself.** Every repository would rewrite the wait, and get the
  stale-revision case wrong.
- **Wait for the cluster, then a GitHub deployment.** Chosen.

## Decision

Add `target: kubernetes-preview`, run on `pull_request` (`opened`, `reopened`, `synchronize`,
`labeled`, `unlabeled`, `closed`) on a runner that can read Flux Kustomizations.

- A pull request carrying `k8s-preview-label` (default `nievah/preview`) gets a GitHub
  deployment for its head SHA, environment `preview-pr-<number>`, transient, with no required
  contexts (its own checks are still running). The run waits for the Kustomization
  `k8s-preview-kustomization` (default `previews/pv-{repo}-{number}`) to be `Ready=True` with a
  `lastAppliedRevision` naming that SHA, then marks the deployment `success` with
  `k8s-preview-url` as its `environment_url`. The repository's end-to-end workflow runs on that
  `deployment_status`.
- **Ready alone is not enough.** A Kustomization stays Ready for the previous head until Flux
  picks up the push, and the input provider polls on an interval. Without the SHA, the suite
  would test the old code and pass.
- A missing Kustomization or a `Ready=False` one is waited on, because the provider may not have
  polled and Flux retries; the timeout's failure status carries what the cluster last said.
- The success status retires the earlier heads' deployments (`auto_inactive`), so one
  deployment per pull request reads active.
- Closing a labelled pull request or taking the label off marks its deployments `inactive`; a
  list GitHub refuses only warns. The cluster tears the preview down; the run touches no
  cluster. A pull request closed without the label had no preview, and nothing is called.
- The job itself is the check on the head. A success status GitHub does not accept fails the
  run, because nothing would then test the preview.

## Consequences

- `auth-token` must be an App token with `deployments: write`: a deployment status written
  with GITHUB_TOKEN starts no workflow, so the suite would never run.
- The runner needs `get` on Kustomizations in the namespace named, and nothing else. A runner
  set in the cluster that reaches the preview namespaces only (the infra side of ADR-0044) has
  it.
- Rollback is not this target's: a preview is disposable. A verified rollout and revert for
  real environments is #90, with Flagger.
