# Glossary

<!-- sources: action.yml, scripts/resolve-mode.sh, scripts/preflight.sh,
     scripts/publish-capability.sh, scripts/gen_docs_index.py, scripts/deploy-gitops-pr.sh -->

The words these pages use that mean something specific in Tremvok. Terms shared by the other
Magma Moose tools are at the [suite hub](https://docs.magmamoose.com/).

| Term | What it means here |
| --- | --- |
| **Target** | The kind of destination a run deploys to, set with the `target` input: `github-pages`, `cloudflare-docs`, `cloudflare-workers`, `azure-functions-zip`, `azure-apim-policy`, `s3-cloudfront`, `lambda-zip`, `terragrunt`, `ansible`, `gitops-pr` or `kubernetes-preview`. Each target has its own inputs, prefixed with its name. |
| **Adapter** | The script in `scripts/` that does one target's deploy, such as `scripts/deploy-s3-cloudfront.sh`. Everything before and after it is shared by every target. |
| **Mode** | What a run does: `deploy` (publish to the environment), `preview` (publish somewhere production doesn't serve) or `rollback`. The default, `auto`, reads the event: a push or a manual run deploys, a pull request previews. See [Glossary: rollback](#rollback). |
| **Preview** | A copy of a pull request's change that takes no production traffic: an S3 prefix, a Lambda version without the alias, a Worker version with a preview alias, an Azure slot. Targets with no such place build and check on a pull request and publish nothing. |
| **Preview alias** | The name a preview lives under, `pr-<number>`. It stays the same across pushes, so links in the pull-request comment keep working. |
| **Verify** | The request Tremvok makes after a deploy (`verify-url`), retried until it answers `verify-status` with any `verify-header`. A deploy that uploaded but isn't served fails here. |
| **Honest skip** | A run that deploys nothing and says why, instead of failing on a credential it was never going to have: a fork's pull request, or no AWS or Azure credential configured. The `skipped` output is `true`. |
| **OIDC** | The short-lived identity token GitHub mints for a workflow run (`permissions: id-token: write`). Tremvok trades it for a cloud session (an AWS role, an Azure federated credential, a Google workload identity), so no cloud key is stored in the repository. |
| **Sink** | Somewhere a run reports its outcome: the sticky pull-request comment, Slack, Teams. A sink that fails only warns; it never fails a deploy. |
| **Sticky comment** | The one pull-request comment a run creates and then updates on every push, instead of adding a new one. |
| **Deployment record** | One row in the optional Tremvok API's history, written when `api-url` is set. See the [API reference](api.md). |
| **Stack** | For `terragrunt`, a directory holding a `terragrunt.hcl`. |
| **Approval gate** | The `terragrunt` rule that an independent pull-request approval is what authorises an apply. It's Tremvok's own check (`scripts/approval-gate.sh`), not a GitHub environment. |
| **Plan pin** | A `plan.pin` file in a stack that states what its plan does (`No changes.` or a `Plan:` line). A plan that differs fails the check. |
| **Drift run** | A scheduled `terragrunt` run that plans everything and reports what changed outside a pull request. |
| **Overlay** | A kustomize directory per environment (`k8s/overlays/acc`, `k8s/overlays/prd`) that a GitOps controller applies. |
| **Deploy PR** | The pull request `gitops-pr` opens to move an image tag in one overlay. Merging it is the deployment. |
| **Promotion** | Moving what one overlay runs on to the next one. `gitops-pr` opens the next overlay's deploy PR when the previous one merges. |
| **Preview claim** | `gitops-pr` with `gitops-preview-labels`: the first open pull request carrying a preview label holds the environment, and later ones lose the label. |
| **House tool** | A Magma Moose repository other repositories consume: an action, a reusable workflow, a CLI or a service. Tremvok is one. |
| **Capability declaration** | A house tool's `capability.json`, which says what it does, which inputs steer it and where it stops. See [Declare what your tool does](guides/capability-registry.md). |
| **Docs corpus** | The `llms.txt`, `llms-full.txt` and search index a `cloudflare-docs` build writes, and the `index/<repo>.json` it publishes to R2 for the docs MCP server to read. |
| **Docs router** | The Worker in `workers/docs-router/` that serves `docs.magmamoose.com` and reaches each site's Worker over a service binding. |

## Rollback

`mode: rollback` is accepted and, for the targets that take it, deploys exactly as `deploy`
does: it publishes the artifact the run has, not an earlier one. No target re-publishes a
previous version by itself; that's on the [Roadmap](roadmap.md). To roll back today, deploy the
earlier build again, or for `gitops-pr` revert the deploy PR's merge.
