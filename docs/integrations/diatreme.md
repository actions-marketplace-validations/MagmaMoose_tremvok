# Tremvok and Diatreme

<!-- sources: .github/workflows/release.yml, scripts/deploy-gitops-pr.sh, action.yml -->

[Diatreme](https://docs.magmamoose.com/diatreme/) decides what version something is and
releases it. Tremvok takes the released thing and gets it live. They meet in three places:
Diatreme releases Tremvok itself, a Diatreme GitHub Release starts Tremvok's `gitops-pr` target
in your repository, and Diatreme publishes its documentation with Tremvok.

Counterpart page: [Diatreme and Tremvok](https://docs.magmamoose.com/diatreme/integrations/tremvok/).

## A Diatreme release starts a GitOps deploy

This is the boundary you wire yourself, in a repository whose image Diatreme builds and whose
kustomize overlays a GitOps controller applies.

| Direction | What crosses | Contract |
| --- | --- | --- |
| Diatreme to Tremvok | A published GitHub Release | Tremvok runs on `release: { types: [published] }` and reads `.release.tag_name`, `.release.prerelease` and `.release.html_url` from the event payload. Diatreme publishes the Release after the image is in the registry. |
| Diatreme to Tremvok | A prerelease promoted to stable | Diatreme's `promote-from` releases a candidate such as `v1.4.0-rc.2` as `v1.4.0`, the same image. With `gitops-prereleases-until: acc`, Tremvok finds acc already running the candidate and opens the prd deploy PR directly. |
| Tremvok to Diatreme | A merged deploy PR, a push touching only the overlays | Diatreme's `deploy-paths` (a JSON array such as `["k8s/overlays/acc", "k8s/overlays/prd"]`) makes `mode: ci` skip the image build for that pull request, and makes `mode: release` refuse that push before it tags anything. |

Wire them together like this. The release workflow is Diatreme's; the deploy workflow is
Tremvok's:

```yaml
# .github/workflows/release.yml (Diatreme)
on:
  push:
    branches: [main]
    paths-ignore: ['k8s/overlays/**']    # merging a deploy PR is not a release
permissions:
  contents: write
  id-token: write      # Diatreme's token broker
  packages: write      # the release image
jobs:
  release:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7.0.1
      - uses: magmamoose/diatreme@<sha> # v2.16.0
        with:
          mode: release
          versioning-tool: gitversion
          image_name: app
          deploy-paths: '["k8s/overlays/acc", "k8s/overlays/prd"]'
```

```yaml
# .github/workflows/deploy.yml (Tremvok)
on:
  release: { types: [published] }
  push:
    branches: [main]
    paths: ['k8s/overlays/acc/**', 'k8s/overlays/prd/**']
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

The full Tremvok side is in [Promote a release through GitOps overlays](../guides/gitops-pr.md).

**When one side is missing.** Without Diatreme, any process that publishes a GitHub Release
with a tag that names an image tag works the same way, and `gitops-tag` deploys a tag by hand.
Without `deploy-paths` or the `paths-ignore`, merging a deploy PR cuts a release, and that
release opens a deploy PR for itself. A prerelease is skipped by Tremvok unless
`gitops-prereleases: true`.

## Diatreme releases Tremvok

Tremvok's own `.github/workflows/release.yml` (provisioned by [Caldrith](caldrith.md)) runs
`magmamoose/diatreme` pinned by SHA (`v2.16.0` at the time of writing) with `mode: release`,
`versioning-tool: gitversion` and `environment: prod`. `GitVersion.yml` reads Conventional
Commits: `feat:` is a minor bump, `fix:` a patch, and `!` or `BREAKING CHANGE:` a major. The
`id-token: write` permission is there for Diatreme's token broker.

After a stable release, a step of that workflow moves the floating major tag (`v2`) to the new
release. That is the tag you pin with `MagmaMoose/tremvok@v2`, so a release that broke an input
would reach every caller on its next run. On a pull request Diatreme runs `mode: ci` only when
the repository has a `Dockerfile` or `docker-bake.hcl`, and Tremvok has neither, so the
`diatreme` check on its pull requests has no image to build.

## Diatreme's docs

Diatreme publishes [its documentation](https://docs.magmamoose.com/diatreme/) through Tremvok's
`cloudflare-docs` target, as a public site. See
[the docs boundary every tool shares](index.md#the-docs-boundary-every-tool-shares).
