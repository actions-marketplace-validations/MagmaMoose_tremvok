# Set Tremvok up

<!-- sources: action.yml, examples/ -->

Pick a target, add the job, and grant the permissions that target needs. Each target has a
guide of its own, with a workflow you can copy. The [action reference](action-reference.md) has
every input and the exact permission block per target.

If you've never run Tremvok, start with the [Quickstart](getting-started/quickstart.md).

| You want to | Target | Guide |
| --- | --- | --- |
| Publish an MkDocs site to GitHub Pages | `github-pages` | [Publish to GitHub Pages](guides/github-pages.md) |
| Publish an MkDocs site to Cloudflare | `cloudflare-docs` | [Publish to Cloudflare Workers](guides/cloudflare-docs.md) |
| Deploy a Cloudflare Worker | `cloudflare-workers` | [Deploy a Cloudflare Worker](guides/cloudflare-workers.md) |
| Deploy an Azure Function App | `azure-functions-zip` | [Deploy an Azure Function App](guides/azure-functions-zip.md) |
| Publish API Management policies | `azure-apim-policy` | [Publish API Management policies](guides/azure-apim-policy.md) |
| Deploy a static site to S3 and CloudFront | `s3-cloudfront` | [S3 and Lambda](guides/s3-cloudfront-and-lambda.md) |
| Deploy a Lambda package | `lambda-zip` | [S3 and Lambda](guides/s3-cloudfront-and-lambda.md) |
| Plan and apply Terragrunt stacks | `terragrunt` | [Terragrunt from pull requests](guides/terragrunt.md) |
| Run an Ansible playbook | `ansible` | [Run an Ansible playbook](guides/ansible.md) |
| Promote a release through GitOps overlays | `gitops-pr` | [Promote through GitOps overlays](guides/gitops-pr.md) |
| Share preview environments by label | `gitops-pr` | [Share preview environments](guides/preview-claims.md) |
| Report a Flux preview on a pull request | `kubernetes-preview` | [Report a Kubernetes preview](guides/kubernetes-preview.md) |

This page used to hold every guide in one place. The headings below keep the old links working
and point to where each section lives now.

## The workflow, per target

### `github-pages`

See [Publish an MkDocs site to GitHub Pages](guides/github-pages.md).

### `cloudflare-docs`

See [Publish an MkDocs site to Cloudflare Workers](guides/cloudflare-docs.md). The capability
registry section is now [Declare what your tool does](guides/capability-registry.md).

### `cloudflare-workers`

See [Deploy a Cloudflare Worker](guides/cloudflare-workers.md).

### `azure-functions-zip`

See [Deploy an Azure Function App](guides/azure-functions-zip.md).

### `azure-apim-policy`

See [Publish Azure API Management policies](guides/azure-apim-policy.md).

### `gitops-pr`

See [Promote a release through GitOps overlays](guides/gitops-pr.md). Preview environments by
label are in [Share preview environments by label](guides/preview-claims.md).

### `kubernetes-preview`

See [Report a Kubernetes preview on the pull request](guides/kubernetes-preview.md).

### `s3-cloudfront` and `lambda-zip`

See [Deploy a static site to S3 or a Lambda package](guides/s3-cloudfront-and-lambda.md).

### `terragrunt`

See [Plan and apply Terragrunt from pull requests](guides/terragrunt.md), then
[Apply when a pull request merges](guides/terragrunt-apply-on-merge.md),
[Roll a change one node at a time](guides/terragrunt-rolling.md) and
[Plan a named pull request by hand](guides/terragrunt-manual-runs.md).

#### Which stacks a change plans

See [Which stacks a change plans](guides/terragrunt.md#which-stacks-a-change-plans).

### Credentials for the providers, which are not the state backend's

See [Give Terragrunt its cloud credentials](guides/terragrunt-credentials.md).

### Per-stack state credentials

See [Per-stack state credentials](guides/terragrunt-credentials.md#per-stack-state-credentials).

### `ansible`

See [Run an Ansible playbook](guides/ansible.md).

## An IAM role the workflow can assume

See [An IAM role the workflow can assume](guides/s3-cloudfront-and-lambda.md#an-iam-role-the-workflow-can-assume).

## Secrets for the ansible target

See [Secrets for the ansible target](guides/ansible.md#secrets-for-the-ansible-target).

## (Optional) The Tremvok API

See [Record deployments in the Tremvok API](guides/deployment-api.md).

### One promotion PR for a suite

See [One promotion pull request for a suite](guides/gitops-pr.md#one-promotion-pull-request-for-a-suite).
