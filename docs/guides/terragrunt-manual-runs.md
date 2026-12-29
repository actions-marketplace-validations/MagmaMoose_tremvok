# Plan a named pull request by hand

<!-- sources: action.yml, scripts/terragrunt-pr-head.sh -->

Point a manual run at one pull request: its reviews gate the apply, its thread gets the plan
comment, and its head commit gets the check run. This extends [Plan and apply Terragrunt from
pull requests](terragrunt.md).

## The workflow

`terragrunt-pull-request` points a manual run at one pull request: its reviews are what the
approval gate reads, its thread is where the plan comment goes, and its head commit is what
the check run is published against.

```yaml
on:
  workflow_dispatch:
    inputs:
      pull_request:
        description: 'Pull request number to plan. Empty plans the default branch.'
        type: string
        default: ''

jobs:
  terragrunt:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<pinned sha>  # v7.0.1
        with:
          fetch-depth: 0
          # GitHub's merge of the pull request into its base: what lands on the default
          # branch if it merges. Empty falls back to the ref the run started from.
          ref: ${{ inputs.pull_request && format('refs/pull/{0}/merge', inputs.pull_request) || '' }}

      - uses: MagmaMoose/tremvok@v2
        with:
          target: terragrunt
          # Not optional here. Without it the action checks the workflow ref out again and
          # the merge tree is gone.
          checkout: false
          terragrunt-pull-request: ${{ inputs.pull_request }}
```

Checking out the right tree is yours, not Tremvok's: the action never fetches a merge ref, it
plans whatever is on disk. When the named pull request's head commit is not in that tree the
run warns and carries on, because `checkout: false` with a partial tree is a legitimate
choice. Two things fall out of this shape. You dispatch from the default branch and name the
pull request by number, so the "a manual run must start from main" rule still passes with no
exception. And `refs/pull/<n>/merge` does not exist while the pull request has conflicts, so
`actions/checkout` fails with git's own message before Tremvok runs at all.

`terragrunt-scope: auto` means the stacks that pull request touches whenever a pull request is
in scope, however it got there. `all` stays legal: plan the whole estate, gate on that pull
request's approval, comment on that pull request. A fork pull request is refused on this path,
exactly as the automatic one refuses fork code before it reaches a deploy credential.

## If something goes wrong

The refusals this path prints (`terragrunt-pull-request: '<value>' is not a pull-request
number`, `could not read pull request #<n> from <owner/repo>`) are in
[Troubleshoot the terragrunt target](../troubleshooting/terragrunt.md).
