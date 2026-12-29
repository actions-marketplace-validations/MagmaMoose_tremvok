# Quickstart

<!-- sources: action.yml, examples/deploy-s3-cloudfront.yml, scripts/validate-inputs.sh,
     scripts/resolve-mode.sh, scripts/deploy-s3-cloudfront.sh, scripts/verify-live.sh -->

Deploy a static site to S3 and CloudFront with Tremvok, get a preview on a pull request, and see
the run prove the site is live. It takes about fifteen minutes if the bucket and the
distribution already exist.

If your first target is something else, the steps have the same shape: add the workflow, open
a pull request, merge. Pick your target's guide from [Set Tremvok up](../setup.md).

## Before you start

- A repository whose build writes a static site to a directory (`dist/` below).
- An S3 bucket that serves the site, and a CloudFront distribution in front of it.
- Permission to create an IAM role in the AWS account, and GitHub's OIDC provider
  (`token.actions.githubusercontent.com`) registered in IAM.

## 1. Create the deploy role

Create a role with this trust policy, replacing `<account>`, `my-org/my-site` and the branch.
It lets this repository's `main` branch assume the role with the run's OIDC token, and nothing
else:

```json
{
  "Effect": "Allow",
  "Principal": { "Federated": "arn:aws:iam::<account>:oidc-provider/token.actions.githubusercontent.com" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com" },
    "StringLike": { "token.actions.githubusercontent.com:sub": "repo:my-org/my-site:ref:refs/heads/main" }
  }
}
```

Give it `s3:PutObject`, `s3:DeleteObject` and `s3:ListBucket` on the bucket, and
`cloudfront:CreateInvalidation` on the distribution. For previews on pull requests, add a
second statement for the subject `repo:my-org/my-site:pull_request`.

## 2. Set the repository variables

Under **Settings > Secrets and variables > Actions > Variables**, add `SITE_BUCKET`,
`CLOUDFRONT_DISTRIBUTION`, `SITE_URL` (for example `https://example.com`) and
`DEPLOY_ROLE_ARN`. None of them is a secret.

## 3. Add the workflow

Save this as `.github/workflows/deploy.yml`:

```yaml
name: Deploy
on:
  push: { branches: [main] }
  pull_request:
  workflow_dispatch:

permissions:
  contents: read
  id-token: write        # assume the deploy role
  pull-requests: write   # the sticky preview comment

concurrency:
  group: deploy-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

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
          aws-region: eu-west-1
          aws-role-to-assume: ${{ vars.DEPLOY_ROLE_ARN }}
          s3-bucket: ${{ vars.SITE_BUCKET }}
          cloudfront-distribution-id: ${{ vars.CLOUDFRONT_DISTRIBUTION }}
          cloudfront-site-url: ${{ vars.SITE_URL }}
          verify-url: ${{ vars.SITE_URL }}
```

## 4. Open a pull request

Commit the workflow on a branch and open a pull request. Tremvok resolves `mode: auto` to
`preview`, uploads the build under `previews/pr-<number>/` in the bucket, and posts a comment
with the preview's URL, like the one on the [home page](../index.md#a-60-second-example). Every
later push updates the same comment.

A pull request from a fork is skipped with
`Tremvok skipped: this pull request comes from a fork`: a fork's run can't read your secrets or
assume your role, so it doesn't try.

## 5. Merge it

The push to `main` resolves to `deploy`. The run syncs `dist/` to the bucket, invalidates the
distribution, and requests `SITE_URL`. The step's log ends with the verification result, and the
run is green only once the site answers `200`.

## Verify

Check the run's summary: `deployed` and `verified` are both `true`. Then:

```bash
curl -sI https://example.com/ | head -1
```

To make the check stricter, add `verify-header: content-security-policy` (or any header your new
build adds). An old build answers `200` as well, so a header that only the new one sends is what
proves the deploy landed.

## Undo it

Delete `.github/workflows/deploy.yml` to stop deploying. The objects stay in the bucket. To
remove a preview, delete its `previews/pr-<number>/` prefix.

## If something goes wrong

- `these inputs do not apply to target: s3-cloudfront`: an input belongs to another target.
  The message names it.
- `STS refused to assume <role-arn>`: the trust policy doesn't match this repository or ref.
- `artifact-path 'dist' contains no files. Refusing to sync`: the build produced nothing, and
  Tremvok refused to sync an empty directory over your live site.

Every message is explained in [Troubleshooting](../troubleshooting.md).

## Next

- [Deploy a static site to S3 or a Lambda package](../guides/s3-cloudfront-and-lambda.md) has the
  rest of this target, and Lambda.
- [Action reference](../action-reference.md) lists every input.
- [How Tremvok fits with the other Magma Moose tools](../integrations/index.md).
