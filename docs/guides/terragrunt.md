# Plan and apply Terragrunt from pull requests

<!-- sources: action.yml, scripts/deploy-terragrunt.sh, scripts/approval-gate.sh,
     scripts/terragrunt-changed-files.sh, scripts/preflight-urls.sh -->

Plan every Terragrunt stack a pull request touches, post the plan on the pull request, and apply
it when someone other than the author approves. At the end you have a required check that keeps
an unapplied change from merging, and a weekday schedule that reports drift.

Before you start you need the stacks under one root (`terragrunt-root`), and a credential for
every cloud their backends and providers use. That second part trips most people up, so read
[Give Terragrunt its cloud credentials](terragrunt-credentials.md) first.

## The workflow

```yaml
on:
  pull_request:
  pull_request_review: { types: [submitted, dismissed] }
  push: { branches: [main], paths: ['terraform/**'] }
  schedule: [{ cron: '0 5 * * 1-5' }]   # the weekday drift run

permissions:
  contents: read
  id-token: write
  pull-requests: write
  checks: write          # the check run that makes apply-before-merge enforceable
```

An independent pull-request approval is the apply authorisation. Approving applies the
stacks, and the check run turns green once they are applied. `terragrunt-apply-operators`
names who may force one by hand; empty means nobody, so that path fails closed.

**Approving is what applies, and the run has to be the approval.** A `pull_request` run that
finds an approval already standing plans and reports rather than applying it: the approval was
given for the commit it was given for, and a commit pushed after it has not been reviewed. The
check run then reads `Approved, but not applied for this commit`. Dismiss the approval and
re-approve to apply the commit in front of you. This is what `pull_request_review` is doing in
the triggers above, and a workflow without it never applies at all. A review that is a comment
or a change request is not an approval either, so it plans.

**No AWS credential is required.** Terragrunt takes its credentials from the backend and
provider blocks in your own configuration, so an estate on Azure, GCP or a private cloud runs
without `aws-role-to-assume` and without `id-token: write`; drop both from the block above if
nothing in the run reaches AWS. [Per-stack state credentials](terragrunt-credentials.md#per-stack-state-credentials)
below is how a state-backend key reaches one stack and not the others.

The gate is the action's own (`scripts/approval-gate.sh`), so it needs no GitHub
`environment:`. Add an `environment:` to your job only if you want what an environment adds
beyond the gate: a wait timer, or secrets scoped to it.

## Cancelling a plan without stranding a state lock

A caller usually cancels the previous run when a newer push or review arrives
(`cancel-in-progress`). A cancelled `tofu` can be killed before it releases the state lock, and a
stranded lock fails every later run on that stack, each after waiting out its lock timeout,
until somebody force-unlocks it by hand. One stack's lock then fails every pull request that
plans that stack, whatever the pull request changes.

So a plan that a newer event cancels does not take the lock. `terragrunt-plan-lock: auto` (the
default) plans with `-lock=false` on a `pull_request` run and on a `pull_request_review` that
does not approve, and both only ever plan. Everything that can apply keeps the lock: an
approving review, a push, a schedule and a manual run. An apply always locks. `always` puts the
lock back on every plan.

What no lock costs: a plan that reads state while another run applies can show a diff the apply
is halfway through making. It is a pull-request comment, redone on the next push, and never the
plan that is applied, because an apply re-plans or applies a saved plan that `tofu` refuses when
the state has moved.

Keep not cancelling an apply. Only a plan can go without the lock.

If a lock is already stranded, the failing job's log names it (`ID`, `Path`, `Who`, `Created`).
Check that nothing is running, then release it from that stack's backend with
`tofu force-unlock <ID>`. The ID is also the blob lease ID on `azurerm`.

## Which stacks a change plans

A stack is a directory holding `terragrunt.hcl`. On a pull request or a push, the changed
files decide which of them run:

| The change | The stacks it plans |
| --- | --- |
| A file inside a stack | that stack, however deep the file sits inside it |
| A file above the stacks, such as a shared `root.hcl` | every stack beneath that file's own directory, because every one of them includes it through `find_in_parent_folders` |
| A file directly in `terragrunt-root` | every stack, for the same reason |
| A file under `modules/` (or another excluded directory of shared code) | every stack beneath the nearest directory above it that holds any |
| A file inside a stack named in `terragrunt-exclude` | none: that stack is applied by hand, and it owns everything inside it |
| A file under a directory named in `terragrunt-exclude` by a path, such as `terraform/aws` | none, for the same reason, however many stacks it holds |
| A file outside `terragrunt-root` | none |

A module widens on purpose. Which stacks use it cannot be known without evaluating the HCL, and
the narrow answer, nothing, publishes a green "No Terraform stacks affected" while the change
lands unplanned. Planning is read-only and a stack the module does not reach plans clean, so the
wide answer costs time, not correctness. It stops at the first directory above the module that
holds stacks, so `terraform/acme/_modules/x` never plans `terraform/azure`. Stacks applied
by hand count when deciding where to stop: if every stack there is excluded, the change plans
nothing and the run warns, rather than climbing on to stacks that never include it.

A stack you exclude by name, `edge-gateway-firewall` in `terragrunt-exclude` for a directory of
that name, is the opposite case. A change inside it is not shared configuration: it belongs to a
stack the pipeline must not touch, so it plans nothing at all, rather than being widened to the
stacks beside it and applied from the pull request's base on approval. A directory excluded only
because it sits under an excluded one (`modules/x`) is still shared code.

Everything above is per changed path and the results are merged, so one pull request that edits
a shared root and one stack plans that whole subtree once.

To split one estate across several runs, one per environment on its own runner and credentials
say, give each run the other environments' directories in `terragrunt-exclude` by path and its
own `terragrunt-check-name`. A shared module then plans each environment's stacks in that
environment's run only, and each run keeps its own check and its own pull-request comment.

## Failing fast on an unreachable endpoint

Terragrunt buffers plan output to a file, so a state backend or provider API the runner cannot
reach is not an error: it is a silent wait until `terragrunt-timeout` with an empty log.
`terragrunt-preflight-urls` probes each URL once, with an 8-second timeout, before the first
plan:

```yaml
with:
  target: terragrunt
  # A repository variable, so an unset one probes nothing and the block is safe to copy.
  terragrunt-preflight-urls: ${{ vars.TERRAGRUNT_PREFLIGHT_URLS }}
```

Any HTTP answer passes, `401` and `403` included: an unauthenticated probe of a credentialed
endpoint is supposed to be refused, and being refused proves something is there. Only a curl
code of `000` fails, which is DNS, connection refused, a connect timeout or a TLS failure. A
`5xx` warns and passes, so a transient `503` cannot make this a flake. When something is
unreachable the step prints the runner's egress IP, which is the fact you need next if the
endpoint is IP-allowlisted.

It proves reachability, not authorisation. A passing `403` does not mean your credential
works. Blank lines and `#` comments are ignored, and these URLs are printed into the run log,
so put nothing secret in them. A URL carrying userinfo (`https://user:password@host/`) is
refused outright, and the refusal names the line by its index and shows the URL with the
userinfo replaced, rather than echoing the line. Empty (the default) probes nothing.

## More Terragrunt tasks

- [Apply when a pull request merges](terragrunt-apply-on-merge.md), including a repository with
  one maintainer.
- [Roll a change one node at a time](terragrunt-rolling.md).
- [Plan a named pull request by hand](terragrunt-manual-runs.md).
- [Apply per-environment legs from one job](terragrunt-dispatched-legs.md).

## If something goes wrong

See [Troubleshoot the terragrunt target](../troubleshooting/terragrunt.md). It covers every
check-run title and every refusal this target prints.
