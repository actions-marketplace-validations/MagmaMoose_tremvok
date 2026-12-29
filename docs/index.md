# Tremvok

<!-- sources: action.yml, README.md, scripts/verify-live.sh, scripts/notify-pr-body.sh -->

Your deploy step says it worked, and the site is still serving last week's build. Or every
repository has its own hand-rolled `deploy.yml`, each with its own stored cloud key and its own
way of failing quietly. Tremvok is one GitHub Action that takes a built artifact, deploys it,
checks that it's actually live, and tells people.

## Who it's for

Use Tremvok when you deploy from GitHub Actions and want the same deploy step in every
repository: a docs site, a static site, a Cloudflare Worker, a Lambda or Azure Function, a
Terragrunt estate, an Ansible fleet, or a container image moved through GitOps overlays. You
pick a **target** (the kind of destination) and pass that target's inputs. Cloud sign-in uses
the run's own OIDC token, so the repository stores no cloud key.

It doesn't build your app, cut versions or releases, or apply anything to a Kubernetes cluster.
Your build stays in your workflow, [Diatreme](integrations/diatreme.md) releases, and a GitOps
controller applies what Tremvok proposes.

## A 60-second example

A static site, deployed to S3 and CloudFront on every push to `main`, with a preview for every
pull request:

```yaml
# .github/workflows/deploy.yml
name: Deploy
on:
  push: { branches: [main] }
  pull_request:

permissions:
  contents: read
  id-token: write        # assume the deploy role; no key is stored anywhere
  pull-requests: write   # the sticky preview comment

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7.0.1
      - run: npm ci && npm run build

      - uses: MagmaMoose/tremvok@v2
        with:
          target: s3-cloudfront
          artifact-path: dist
          s3-bucket: ${{ vars.SITE_BUCKET }}
          cloudfront-distribution-id: ${{ vars.CLOUDFRONT_DISTRIBUTION }}
          cloudfront-site-url: https://example.com
          aws-role-to-assume: ${{ vars.DEPLOY_ROLE_ARN }}
          aws-region: eu-west-1
          verify-url: https://example.com
```

On a pull request the run uploads the build under `previews/pr-<number>/` in the bucket, and
posts one comment on the pull request that it updates on every push. The comment's Markdown
source looks like this:

```text
### Tremvok — preview `s3-cloudfront` to `preview`

| | |
|:--|:--|
| Status | `success` |
| URL | https://example.com/previews/pr-42/ |
| Verified | `true` |
| Commit | `3f9c2a1b7d4e` |

[Workflow run](https://github.com/<owner>/<repo>/actions/runs/<run-id>)
```

On a push to `main` the same step syncs the site, invalidates CloudFront, and then requests
`verify-url` up to six times, ten seconds apart, until it answers `200`. If it never does, the
run fails, even though the upload succeeded. That check is the point: a deploy platform reports
success when it accepts an artifact, not when your site serves it.

An input that belongs to a different target (say `ansible-playbook` here) fails the run before
anything happens, naming the input and the target.

## Where to go next

- [Quickstart](getting-started/quickstart.md): the example above, step by step, with the IAM
  role it needs.
- [Set Tremvok up](setup.md): one guide per target. The most used are
  [publishing a docs site](guides/cloudflare-docs.md),
  [Terragrunt from pull requests](guides/terragrunt.md) and
  [promoting a release through GitOps overlays](guides/gitops-pr.md).
- [Action reference](action-reference.md): every input and output, and the permissions each
  target needs.
- [How Tremvok fits with the other Magma Moose tools](integrations/index.md).
- [Architecture](architecture.md): why it's built this way, and the failure each guard
  prevents. New words are in the [Glossary](glossary.md).
