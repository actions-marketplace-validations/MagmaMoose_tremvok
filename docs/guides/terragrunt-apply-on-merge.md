# Apply Terragrunt when a pull request merges

<!-- sources: action.yml, scripts/resolve-merged-pr.sh, scripts/approval-gate.sh,
     scripts/deploy-terragrunt.sh -->

Let a merge to the default branch apply what it merged, instead of applying on approval before
the merge. Read [Plan and apply Terragrunt from pull requests](terragrunt.md) first: this page
changes one step of that workflow.

## Turn it on

Off by default. A push to the default branch plans and applies nothing unless you ask for
more:

```yaml
with:
  target: terragrunt
  terragrunt-apply-on-merge: 'true'
```

A push event carries no pull request, and the approval that authorises an apply belongs to the
pull request the commit was merged from. With this on, the run resolves that pull request from
the commit (`GET /repos/{repo}/commits/{sha}/pulls`, so squash, merge-commit and rebase merges
all resolve) and reads its reviews. Three outcomes, kept distinct on purpose:

| On the default branch, with apply-on-merge on | What happens |
| --- | --- |
| Merged from a pull request that had an independent approval | the affected stacks are applied, and the plan comment on that pull request is rewritten to the result |
| Merged without one, or pushed directly | plans and applies nothing, commenting on the merged pull request when there is one to comment on. The run exits `0` and the check run is `neutral` / `Planned; not applied` |
| The API could not be read, and there were pending changes | nothing is applied and the run **fails**, with a `failure` check run published first. An API outage must never read as "nobody approved" |

Where several merged pull requests are associated with one commit, the one whose base branch
is the branch that was pushed wins; among the rest, the oldest merge does. Neither unreadable
answer (the review list or the commit-to-pull-request lookup) refuses unless there was
something to apply, so a merge where every stack plans clean is not turned red by an API blip.
Both still warn, so a token missing `pull-requests: read` does not stay invisible until the
first merge that changes something.

An unapproved merge is reported rather than failed: it is a branch-protection matter, not a
broken build, and turning the default branch red does not fix it while leaving the stacks
unapplied and invisible would. The scheduled drift run keeps reporting them, and
`terragrunt-apply: force` applies them by hand.

`terragrunt-apply-on-merge` is deliberately not a value of `terragrunt-apply`. That input
answers "who may authorise an apply?"; this one answers "should a merge commit apply at all?".
With it on, the path needs `pull-requests: read` on the token, which the `pull-requests: write`
above already covers.

## When there is nobody to approve

An independent approval needs a second person. In a repository with one maintainer nobody can
give it, so `terragrunt-apply-on-merge: 'true'` never applies anything. `without-approval` makes
the merge the authorisation:

```yaml
on:
  pull_request:
  push: { branches: [main], paths: ['terraform/**'] }
  schedule: [{ cron: '0 5 * * 1-5' }]
  workflow_dispatch:
    inputs:
      apply:
        description: 'Stacks to plan and apply by hand. Empty plans everything and applies nothing.'
        type: string
        default: ''

jobs:
  terragrunt:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<pinned sha>  # v7.0.1
        with: { fetch-depth: 0 }
      - uses: MagmaMoose/tremvok@v2
        with:
          target: terragrunt
          checkout: false
          terragrunt-apply-on-merge: without-approval
          # Only the stacks a merge changed. A module change is planned on its pull request.
          terragrunt-scope: ${{ github.event_name == 'push' && 'direct' || 'auto' }}
          terragrunt-hold-destroys: 'true'
          # The way past both: somebody read the plan and names what to apply.
          terragrunt-stacks: ${{ inputs.apply }}
          terragrunt-apply: ${{ inputs.apply && 'force' || 'auto' }}
          terragrunt-apply-operators: your-login
```

A pull request plans and comments as usual, and its check run is a `success` titled `Planned;
nothing applied until it merges`, because nothing has to happen first. A merge from a pull
request applies, and the plan comment on that pull request is rewritten to the result. A direct
push still plans and applies nothing. An unreadable commit-to-pull-request lookup with changes
pending still fails the run, because the run cannot tell the commit came from a pull request.

The merge is then the only review, and that is what the other inputs are for. Anyone who can
merge can apply, so:

- **`terragrunt-scope: direct` on the push** applies only the stacks the merge changed. A module
  or a shared `root.hcl` reaches stacks nobody named, and whatever was pending in them would go
  with it. So its pull request plans the stacks it reaches, its merge applies none of them, and
  the run warns with the path. A `.md` file counts for nothing.
- **`terragrunt-hold-destroys`** stops the run before anything is applied when any stack's saved
  plan destroys, replaces or forgets something, or cannot be read back. The check run is a `failure`
  titled `Apply held: a plan destroys`. If state moves after that check, a stack that still has
  changes fails rather than applying a plan nobody read, and the others carry on. It cannot be
  combined with `terragrunt-rolling`, which plans each unit on its own.
- **`terragrunt-plan-pin: plan.pin`** lets a change say what its plan does, in a file the
  reviewer reads in the diff. A stack the change reached directly is compared with the first
  line of its `plan.pin` that is not blank and not a `#` comment:
  `Plan: 0 to add, 0 to change, 1 to destroy.` or `No changes.`, counted from the saved plan.
  The plan comment shows whether each pinned stack matches. A plan that differs fails the pull
  request's check, and on the merge applies nothing and fails the run, so a change whose state
  moved on since it was reviewed never lands. A stack whose plan matches is past the hold,
  because its pin declared what it destroys, and applies that plan or nothing. A module or a
  shared file holds no stack to its pin, and neither does a scheduled run.
- **`terragrunt-stacks` with `terragrunt-apply: force`** is the way past all three, by an actor named
  in `terragrunt-apply-operators`. Each path must be a stack the pipeline runs, so it cannot reach
  one `terragrunt-exclude` keeps out. Put a GitHub `environment:` on the job if only some branches
  may do this.

This is not as strong as an approval, and it is not meant to look like one. With a second person
available, use `'true'`.

## If something goes wrong

The check-run titles this page names (`Planned; not applied`, `Apply held: a plan destroys`,
`Plan differs from its pin`) are explained in
[Troubleshoot the terragrunt target](../troubleshooting/terragrunt.md).
