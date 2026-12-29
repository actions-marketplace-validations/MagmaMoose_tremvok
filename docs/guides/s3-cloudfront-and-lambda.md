# Deploy a static site to S3 or a Lambda package

<!-- sources: action.yml, scripts/deploy-s3-cloudfront.sh, scripts/deploy-lambda-zip.sh,
     scripts/assume-role.sh -->

Two AWS targets that share a role and a bucket shape. `s3-cloudfront` syncs a built static site
to an S3 bucket and invalidates CloudFront. `lambda-zip` uploads a Lambda package under an
immutable key, publishes a version, and moves an alias to it. At the end a push deploys, and a
pull request publishes a preview that production doesn't serve.

Before you start you need an IAM role this repository can assume with its OIDC token (the
[last section](#an-iam-role-the-workflow-can-assume) shows the trust policy), the bucket, and for
`s3-cloudfront` the CloudFront distribution in front of it.

## Deploy a static site to S3 and CloudFront

From [`examples/deploy-s3-cloudfront.yml`](https://github.com/MagmaMoose/tremvok/blob/main/examples/deploy-s3-cloudfront.yml):

```yaml
on:
  push:
    branches: [main]
  pull_request:
  workflow_dispatch:

permissions:
  contents: read
  id-token: write          # assume the deploy role
  pull-requests: write     # the sticky preview comment

concurrency:
  group: deploy-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7.0.1
      - run: npm ci && npm run build          # your build, not Tremvok's
      - uses: MagmaMoose/tremvok@v2
        with:
          target: s3-cloudfront
          artifact-path: dist
          aws-region: ${{ vars.AWS_REGION }}
          aws-role-to-assume: ${{ vars.DEPLOY_ROLE_ARN }}
          s3-bucket: ${{ vars.SITE_BUCKET }}
          cloudfront-distribution-id: ${{ vars.CLOUDFRONT_DISTRIBUTION }}
          cloudfront-site-url: ${{ vars.SITE_URL }}
          verify-url: ${{ vars.SITE_URL }}
          verify-header: content-security-policy
```

What the run does:

1. Refuses to sync when `artifact-path` isn't a directory or holds no files. A build that
   failed quietly and left `dist/` empty would otherwise turn `aws s3 sync --delete` into an
   outage that exits `0`.
2. Syncs in two passes with different cache headers: everything but documents with
   `public, max-age=31536000, immutable`, then `*.html`, `*.json`, `*.xml`, `*.txt` and `*.md`
   with `public, max-age=0, must-revalidate`. Assets go first, so a page never goes live before
   the files it references.
3. Removes objects that are no longer in the build (`s3-delete-orphans`, `auto` by default).
4. Invalidates one wildcard path on the distribution. With no `cloudfront-distribution-id` it
   warns that the CDN keeps serving old objects until their TTL runs out.
5. Requests `verify-url` and fails unless it answers `verify-status` with the `verify-header`
   present. The header check is what catches an upload the site isn't serving yet: the old
   version answers `200` too.

**A pull request deploys a preview** under `<s3-key-prefix>/previews/pr-<number>/` in the same
bucket, and the URL it reports is `cloudfront-site-url` plus that path. The preview never
touches production objects.

## Deploy a Lambda package

From [`examples/deploy-lambda.yml`](https://github.com/MagmaMoose/tremvok/blob/main/examples/deploy-lambda.yml),
with the same triggers and permissions:

```yaml
      - run: python3 scripts/build_api_zip.py --arch arm64   # your packaging script
      - uses: MagmaMoose/tremvok@v2
        with:
          target: lambda-zip
          artifact-path: dist/service.zip
          aws-region: ${{ vars.AWS_REGION }}
          aws-role-to-assume: ${{ vars.DEPLOY_ROLE_ARN }}
          s3-bucket: ${{ vars.ARTIFACT_BUCKET }}
          lambda-function-name: ${{ vars.FUNCTION_NAME }}
          lambda-function-alias: live
          verify-url: ${{ vars.SERVICE_URL }}/healthz
```

What the run does:

1. Uploads the zip to `s3://<s3-bucket>/<s3-key-prefix>/<lambda-version-label>.zip`.
   `lambda-version-label` defaults to the short commit SHA; pass a release tag when
   [Diatreme](../integrations/diatreme.md) has cut one. **The key is immutable:** if it already
   exists with a different digest, the run fails rather than replacing code under a version
   somebody reviewed.
2. Calls `aws lambda update-function-code --publish` and waits for the function to leave
   `Pending`.
3. Compares the `CodeSha256` Lambda reports with the zip it built, and fails when they differ.
4. On a deploy, points `lambda-function-alias` (`live` by default) at the new version, creating
   the alias if it doesn't exist. **A pull request publishes a version and stops**, so the
   package is proven to build, upload and pass Lambda's own validation while the alias keeps
   serving production.

## Verify

The run's `verified` output is `true` when `verify-url` answered as asked. The `url` output is
the site or preview URL, and it's what the sticky pull-request comment links.

## If something goes wrong

See [Troubleshoot the docs, static-site and Worker targets](../troubleshooting/docs-and-sites.md#target-s3-cloudfront-and-target-lambda-zip)
for the target errors, and [Troubleshooting](../troubleshooting.md) for role assumption and the
honest skip on a fork. To roll back, run the workflow by hand (`workflow_dispatch`) at the
commit you want live: it deploys from the default branch, so revert the bad commit first.

## An IAM role the workflow can assume

For the three targets that can use an AWS role. `s3-cloudfront` and `lambda-zip` need one, and
`terragrunt` needs one only when its own backend or providers reach AWS. Tremvok authenticates
with this run's GitHub OIDC token; nothing is stored in the repository.
The role's trust policy is what decides who may use it. Scope
it to the repository **and** the refs that may deploy:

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

`StringLike` on `sub` with a `ref:` prefix, not `repo:owner/name:*`. The wildcard form lets a
pull request from a branch in the same repository assume a production deploy role.

Grant it only what the target needs. For `s3-cloudfront` that's `s3:PutObject`,
`s3:DeleteObject`, `s3:ListBucket` on the one bucket, and `cloudfront:CreateInvalidation` on
the one distribution.

For `lambda-zip` the role needs `s3:GetObject` (for the existence check, which calls
`s3api head-object`) and `s3:PutObject` on the artifact bucket's keys, and
`lambda:UpdateFunctionCode`, `lambda:GetFunction` (used by `aws lambda wait`),
`lambda:UpdateAlias` and `lambda:CreateAlias` on the function.
