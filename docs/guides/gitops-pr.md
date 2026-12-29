# Promote a release through GitOps overlays

<!-- sources: action.yml, scripts/deploy-gitops-pr.sh, scripts/gitops-open-pr.sh,
     scripts/gitops-suite-pr.sh -->

Deploy a released container image through the kustomize overlays a GitOps controller (Flux or
Argo CD) applies, by pull request, one environment at a time. At the end, publishing a release
opens a deploy pull request for your first environment, and merging it opens the next one, so
production only ever runs a build the environment before it ran.

Before you start you need a GitHub App that can write contents and pull requests in the
repository holding the overlays, and a release process that publishes GitHub Releases after the
image is in the registry. [Diatreme](../integrations/diatreme.md) is the house release tool that
does that.

## The workflow

For a service a GitOps controller deploys: Flux or Argo CD applies a kustomize overlay from
Git, and what changes an environment is a commit to that overlay. This target makes that
commit a pull request, one environment at a time, instead of letting image automation push
tags to the branch the cluster reads.

```yaml
on:
  release: { types: [published] }
  push:
    branches: [main]
    paths: ['k8s/overlays/acc/**', 'k8s/overlays/prd/**']

permissions: { contents: read }

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - id: app-token
        uses: actions/create-github-app-token@v2
        with:
          app-id: ${{ vars.DEPLOY_APP_ID }}
          private-key: ${{ secrets.DEPLOY_APP_PRIVATE_KEY }}
      - uses: MagmaMoose/tremvok@v2
        with:
          target: gitops-pr
          mode: deploy
          gitops-overlays: |
            k8s/overlays/acc
            k8s/overlays/prd
          gitops-images: ghcr.io/acme/app
          auth-token: ${{ steps.app-token.outputs.token }}
```

**A release opens the first pull request; a merge opens the next.** On `release: published`
it moves every image in `gitops-images` to the release's tag in the first overlay, on a branch
of its own (`deploy/acc/v1.2.3`), and opens a pull request. When that merges, the push starts
the workflow again: the target finds the merged pull request, reads what it changed in the
`acc` overlay, and opens exactly that for `prd`. So `prd` only ever gets a build `acc` ran, and
a tag a reviewer changed on the branch is the one that travels. Prereleases are skipped unless
`gitops-prereleases: true`, and `gitops-tag` deploys a tag by hand from `workflow_dispatch`.

**An App token, not GITHUB_TOKEN.** A pull request opened with GITHUB_TOKEN starts no workflow,
so its required checks never report and it can never merge. The App needs contents and pull
requests write. Its commits are made through the contents API, so they are signed, which a
signed-commits rule on the base branch requires.

**Only the tag line changes.** The value on each entry's `newTag:` line is rewritten and
nothing else, so a Flux `# {"$imagepolicy": ...}` marker, comments and blank lines survive and
the diff is one line per image. An entry is matched by `newName` where it has one, otherwise
`name`. A digest-pinned entry, one with no `newTag`, and a flow-style entry are refused rather
than half-edited.

**One open deploy PR per overlay.** A newer tag supersedes the open one (closed, branch
deleted), a re-run refreshes it, an overlay that already runs the tag gets none, and an overlay
is never moved backwards: if `prd` runs something newer, or a pull request for a newer tag is
already open, nothing is opened.

**Release candidates.** With `gitops-prereleases: true` a prerelease travels every overlay
like a stable release. `gitops-prereleases-until: acc` stops it at acc instead. When the
candidate is signed off and released as its stable version (Diatreme's `promote-from` releases
`v1.4.0-rc.2` as `v1.4.0`, the same image), the stable release finds acc already running its
candidate and opens the deploy PR for prd directly, so production runs `v1.4.0` and acc is not
deployed twice. A stable release whose candidate acc does not run starts at acc as usual, so prd
only ever gets what acc ran. Tags compare by SemVer: `v1.4.0` is newer than `v1.4.0-rc.2`.

**Turn the image automation off first.** An `ImageUpdateAutomation` writing the same overlay
commits the tag to the branch and leaves the deploy PR with nothing in it. And if the
repository's release workflow also runs on push, give it `paths-ignore` for the overlays:
merging a deploy PR must not cut a release. Diatreme's `deploy-paths` refuses such a release
before it tags anything, and skips the image build on a pull request that only moves tags.

**Set `mode: deploy`.** `auto` reads a push to anything but the default branch as a mistake,
and the overlays' branch is often not the default one (`gitops-base: master` in a repository
whose default is `dev`).

**Verify on the merge, not on the pull request.** Opening a pull request deploys nothing, so
there is nothing to request yet. The run a merge starts is the one where `verify-url` can ask
the environment it deployed to. A pull request run deploys nothing and says so.

## One promotion pull request for a suite

Use `gitops-suite-images` when apps have independent tags. Set one `gitops-suite-overlay` and
the controller's `gitops-base`. A stable branch `<gitops-branch-prefix>/<environment>` retains
pending images and refreshes the same PR. The action merges the current base into that branch;
a merge conflict stops the run instead of resetting pending work.

```yaml
- uses: MagmaMoose/tremvok@v2
  with:
    target: gitops-pr
    mode: deploy
    auth-token: ${{ steps.token.outputs.token }}
    gitops-base: main
    gitops-branch-prefix: chore/promote
    gitops-suite-overlay: k8s/prd
    gitops-suite-images: '{"ghcr.io/example/web":"v1.2.0","ghcr.io/example/api":"v3.1.4"}'
    gitops-suite-repositories: '{"ghcr.io/example/web":"example/web","ghcr.io/example/api":"example/api"}'
```

`gitops-suite-repositories` is optional and creates links to the final selected app releases.
Suite mode ignores stale versions per image, preserving a newer pending release even if an
older event arrives later. It writes only the `newTag` lines; workload resources stay wherever
the overlay references them. The runner needs mikefarah/yq v4, curl and jq. The token needs
repository contents and pull requests write.

For manual dispatch, configure `gitops-suite-allowed-actors` with GitHub logins. Both
`github.actor` and `github.triggering_actor` must match; an empty list denies manual changes.
A caller can resolve an identity-provider group into the authorized login list before this
step. `gitops-suite-allow-downgrade: true` only works on an authorized manual dispatch.
Dry runs produce a plan without a branch, commit or PR.

## If something goes wrong

See [Troubleshoot the gitops-pr target](../troubleshooting/gitops-pr.md). This target has no
rollback mode: revert the deploy pull request's merge, which goes through review like the
deploy did.
