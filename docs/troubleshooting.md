# Troubleshooting

<!-- sources: scripts/, src/tremvok/oidc.py, src/tremvok/api/app.py -->

Every entry here is an error the action or the API actually emits. The message is quoted as it
appears in the log, so search this site for the line your run printed.

This page holds the errors any target can hit: input validation, the honest skips, cloud sign-in
and `build-git-credentials`, plus the deployment-record API. Each target's own errors are on a
page of their own:

| Target | Page |
| --- | --- |
| `github-pages`, `cloudflare-docs`, `s3-cloudfront`, `lambda-zip`, `cloudflare-workers` | [Docs, static-site and Worker targets](troubleshooting/docs-and-sites.md) |
| `terragrunt` | [The terragrunt target](troubleshooting/terragrunt.md) |
| `ansible` | [The ansible target](troubleshooting/ansible.md) |
| `gitops-pr`, preview claims | [The gitops-pr target](troubleshooting/gitops-pr.md) |

## Inputs and setup

### `these inputs do not apply to target: <target>`

The run passed an input belonging to a different target. The log names each one and where it
belongs, and lists all of them at once so you fix them in one pass rather than one per run.

This fires before the checkout, so it costs a couple of seconds. Check the "Applies to" column
in the [action reference](action-reference.md), or drop the input.

There's one thing this can't catch: an input set explicitly to the value it already defaults to.
GitHub gives a composite action no way to tell "unset" from "set to the default". An input
holding its default changes nothing, so the blind spot is harmless.

### `unknown target '<value>'`

`target` accepts `github-pages`, `cloudflare-docs`, `cloudflare-workers`, `s3-cloudfront`,
`lambda-zip`, `terragrunt`, `ansible`, `azure-functions-zip`, `azure-apim-policy` or
`gitops-pr`. The message lists them. There's no default, on purpose: guessing
`github-pages` would silently build a site for someone who meant to deploy a Lambda.

### `Tremvok skipped: this pull request comes from a fork`

Working as designed. A fork can't read your secrets, so the credential is empty and the deploy
would fail with an authentication error that looks like a broken credential rather than a policy
doing its job. The run reports a skip with the reason instead.

`allow-fork-preview: true` exists and is almost always wrong: it converts an honest skip into an
auth error.

### `Tremvok skipped: no AWS credential is available for target: <target>`

Only `s3-cloudfront` and `lambda-zip` raise this, the two targets that call AWS themselves. Set
`aws-role-to-assume`, or configure credentials in an earlier step.

No other target sees it. `github-pages`, `cloudflare-workers` and `ansible` publish somewhere
else, and `terragrunt` takes its credentials from the backend and provider blocks in your own
configuration, which may name AWS, Azure, GCP, a private cloud, or several in one run. Skipping
any of them for a missing AWS credential skips a run that never needed one. If a terragrunt run
does need AWS and has none, terragrunt fails in the provider with a message naming it, which is
the more useful error. Before this was fixed, a terragrunt run with no `aws-role-to-assume` was
skipped outright: every terragrunt step is gated on this skip, so the target quietly did
nothing.

### `could not configure AzureCli Authorizer: ... Please run 'az login'` during a terragrunt plan

Or `exec: "az": executable file not found in $PATH`, which is the same problem on a runner
without the CLI installed.

The state backend has a credential and the **provider** does not. They are different
credentials from different chains: `terragrunt-stack-env` supplies the first, which is why
`init` reads and writes state perfectly well and the failure only arrives once the plan
reaches `provider "azurerm"`. An `ARM_ACCESS_KEY` opens one storage account; it cannot
configure a provider.

Set `azure-client-id`, `azure-tenant-id` and `azure-subscription-id` (the action signs in
with this run's OIDC token before the first plan), or run `azure/login` in an earlier step, or
hand the stacks `ARM_CLIENT_ID` and a secret through `terragrunt-stack-env`. See
[Give Terragrunt its cloud credentials](guides/terragrunt-credentials.md).

### `N stack(s) declare a provider with no credential on this runner`

`terragrunt-credential-preflight` caught the failure above before the first plan rather than
twenty stacks into it. The summary names the cloud, the stacks and the fix.

If it is wrong (the credential is there and the check cannot see it), the useful question is
*how* the provider authenticates. A provider block that configures its own authentication is
not checked at all, so a stack reading `client_id` from a variable is already exempt. What is
left is a chain this action does not know about, and `terragrunt-credential-preflight: warn`
is the escape hatch; `off` turns it off entirely. Both are worth a moment's thought first: the
error it replaces costs a full plan cycle across every stack to say less.

### `Google STS refused the OIDC token for <provider>`

The federation itself, not the permissions. The pool provider's issuer URI or its attribute
condition does not match this run. Check the issuer is the one your enterprise actually mints
tokens from (on GitHub Enterprise Cloud with data residency that is
`https://token.actions.<subdomain>.ghe.com`, not `token.actions.githubusercontent.com`), and
that the attribute condition allows this repository and ref. The message carries Google's own
`error_description` when there is one.

### `the federated identity may not impersonate <service account>`

The opposite half: the pool accepted the token and the service account will not be
impersonated. Grant the pool's `principalSet` `roles/iam.workloadIdentityUser` on that service
account. Or drop `gcp-service-account` entirely and bind the roles to the principalSet, which
is one fewer indirection.

### `gcp-workload-identity-provider must be the provider's full resource name`

A pool is not a provider. It is
`projects/<number>/locations/global/workloadIdentityPools/<pool>/providers/<provider>`: the
project **number**, not its id. Refused before any call, because Google answers a pool name
with a 400 about an invalid audience that names neither the pool nor the provider.

### `terragrunt-credential-preflight must be auto, warn or off`

It is an enum, not a boolean. `true` and `false` are refused rather than read as one of them.

### `role-to-assume is set but this job cannot mint an OIDC token`

Add `permissions: id-token: write` to the job. Without it, GitHub doesn't hand the runner a
token to exchange.

### `STS refused to assume <role-arn>. Check the role's trust policy allows this repository and ref.`

The role exists and the token is valid, but the trust policy doesn't match this run. The usual
cause is a `sub` condition scoped to a branch the run isn't on. See
[the IAM role section](guides/s3-cloudfront-and-lambda.md#an-iam-role-the-workflow-can-assume)
for the policy shape, and note the
`StringLike` on `sub` should carry a `ref:` prefix rather than `repo:owner/name:*`.

### `build-git-credentials line <n> has no ':' between the username and the token`

A line is exactly `<host> <username>:<token>`. The username is written out rather than
guessed, because the forges disagree: `x-access-token` for a GitHub App installation token,
`oauth2` for a GitLab one.

Every message from this input names the line by its index and its host and stops there. The
token is never shown, and neither is the line, because the annotation carrying it is as public
as the repository. Count blank lines and `#` comments when you go looking for line `<n>`: the
index names the line you typed.

### `build-git-credentials line <n> has a token under 8 characters`

Refused rather than used. A real token is never that short, so this is a truncated paste:
usually a secret that resolved to nothing because it isn't set on this repository, leaving the
line half-formed. Masking a string that short would be worse than not masking it: every
occurrence of those few characters in every later line of the log would turn into asterisks.

### `build-git-credentials line <n> starts with a URL, not a host` / `does not start with a host`

Write the bare host: `git.example.invalid`, not `https://git.example.invalid/org/repo.git`.
The rewrite is built from it, and it has to match the host in the dependency URL exactly or
git never applies it. Both refusals name the line by index alone: what's in that field may
itself be a credential.

### `build-git-credentials names host <host> twice`

Two rewrites for one host, and which one git picks isn't defined, so the credential in use
wouldn't be the one you can read off the input. One line per host; if two builds need
different tokens for the same host, they need different jobs.

### `GIT_CONFIG_COUNT holds '<value>', which is not a number`

Something earlier in the job set `GIT_CONFIG_COUNT` to something git can't read. This step
extends that count rather than starting again at 0, so a rewrite an earlier step configured
survives; it can't do that against a value it can't parse. Fix or unset the variable.

### The build still can't clone, and nothing was refused

The rewrite only fires on an exact host match. Check the host in the line is spelled the same
as the host in the dependency URL, and that the token is scoped to the repository being
cloned: an installation token reaches only the repositories its installation was given, and
the clone fails with git's own `Authentication failed` rather than anything Tremvok prints.

## `target: github-pages`

Moved to [Docs, static-site and Worker targets](troubleshooting/docs-and-sites.md#target-github-pages).

## `target: s3-cloudfront` and `target: lambda-zip`

Moved to
[Docs, static-site and Worker targets](troubleshooting/docs-and-sites.md#target-s3-cloudfront-and-target-lambda-zip).

## `target: cloudflare-workers`

Moved to
[Docs, static-site and Worker targets](troubleshooting/docs-and-sites.md#target-cloudflare-workers).

## `target: terragrunt`

Moved to [Troubleshoot the terragrunt target](troubleshooting/terragrunt.md).

## `target: ansible`

Moved to [Troubleshoot the ansible target](troubleshooting/ansible.md).

## `target: gitops-pr`

Moved to [Troubleshoot the gitops-pr target](troubleshooting/gitops-pr.md).

## The API

### `401` on `POST /v1/deployments`

The token failed a check: signature, issuer, audience, expiry, or a `kid` the issuer doesn't
publish. The `detail` field names the check. Compare `api-audience` on the action with
`TREMVOK_OIDC_AUDIENCE` on the function, and check the issuer against `TREMVOK_OIDC_ISSUERS`.

A `403` with `is not allowed to record deployments here` is the owner allowlist. `authorize()` is
deny-by-default, so check `TREMVOK_ALLOWED_OWNERS` is set. An empty value denies everyone.
See the [error table](api.md#errors) for every `detail` string.

The action never fails a deploy because the record didn't land. A deploy that worked and a record
that didn't is a successful deploy.

### `GET /healthz` passes but writes fail

A health check proves the function imported. It proves nothing about the write path, the table,
or the IAM policy. Test with a real signed `POST`. The LocalStack smoke suite exists to make that
cheap.
