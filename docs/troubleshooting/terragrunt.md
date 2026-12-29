# Troubleshoot the terragrunt target

<!-- sources: scripts/deploy-terragrunt.sh, scripts/approval-gate.sh, scripts/resolve-merged-pr.sh,
     scripts/terragrunt-pr-head.sh, scripts/preflight-urls.sh -->

Errors and confusing check-run titles from `target: terragrunt`, quoted as the run prints them.
The setup they refer to is in [Plan and apply Terragrunt from pull requests](../guides/terragrunt.md).
Errors any target can hit, such as cloud sign-in, are on the main
[Troubleshooting](../troubleshooting.md) page.

## `terragrunt-stack-env line <n> has a glob but no KEY=VALUE after it`

Every non-blank, non-comment line is `<glob>` then whitespace then `KEY=VALUE`. A glob on
its own is refused rather than skipped, because a silently dropped line means a stack runs
with no credential and fails at `init` with something far less specific. The companion message
is `line <n> does not assign a KEY=VALUE`, for a line whose KEY does not start with a letter
or an underscore.

The line itself is never printed. This input carries credentials, and the annotation it would
appear in is as public as the repository, so the message names the line by its index (counting
blank and comment lines, so it matches what you typed), the glob, and the KEY, never anything
at or after the first `=`. A line with no whitespace on it at all, `ARM_ACCESS_KEY=…` with the
glob forgotten, is reported as `ARM_ACCESS_KEY=<redacted>` for the same reason.

## A stack initialises against the wrong state account

Order decides it: the first matching line wins for a given key, so a `*` catch-all above a
`*/prod/*` pattern captures everything. Put the specific pattern first.

## `<n> stack(s) failed to plan`

The pull-request comment carries a redacted excerpt for each stack that changed or failed, sized
so the whole comment fits GitHub's limit; the workflow run has every plan in full. Nothing
applies while any stack fails to plan, approval or not.

## `<actor> is not in terragrunt-apply-operators, so cannot force an apply`

`terragrunt-apply: force` skips the approval, so it needs its own authorisation. Empty
`terragrunt-apply-operators` means nobody, and the run refuses rather than applying on the
strength of a flag. The normal path is an independent pull-request approval and needs no list.

## The check run says `Apply required before merge` and stays amber

That's the intended state for a pull request with pending changes. It turns green once the stacks
are applied, which is what makes apply-before-merge enforceable. Get an independent approval:
approving applies the stacks.

## The check run says `Approved, but not applied for this commit`

The pull request carries an independent approval, but this run was not started by it, so it
planned and reported instead of applying. An approval applies the commit it was given for: the
usual way to see this is an approval on one commit followed by a push of another, where
applying the new one would apply a commit nobody reviewed.

Dismiss the approval and re-approve to apply the commit in front of you. If the workflow has no
`pull_request_review` trigger, add one (`types: [submitted, dismissed]`) or nothing will ever
apply. `terragrunt-apply: force` applies by hand for an actor named in
`terragrunt-apply-operators`.

The same state appears when the run was triggered by a review that is a comment or a change
request rather than an approval, and on a `workflow_dispatch` that names a pull request with
`terragrunt-pull-request`: dispatching a workflow is not approving a commit, so that path plans
and `terragrunt-apply: force` is its apply.

## `could not read the reviews of #<n>`

The API call failed. The run refuses to apply rather than treating an unreadable review list as
"nobody objected". Retry, or check the token has `pull-requests: read`. On a push to the
default branch with `terragrunt-apply-on-merge: true` this also **fails the run**, after
publishing the check run and the comment: nothing blocks a merge that has already happened, so
a quiet skip would leave stacks unapplied with nobody told. It fails only when there were
pending changes it would have applied. A merge whose stacks all plan clean reports success,
because refusing to apply nothing is not a refusal.

## The check run says `Planned; not applied`

Real changes were found and none were applied, on a run with `terragrunt-apply-on-merge: true`
and no open pull request: a push whose commit came from no merged pull request, one merged
without an independent approval, or the scheduled drift run, which never applies. `neutral`
rather than `action_required` on purpose: this check lands on a commit that is already on the
branch, so there is no merge left to block, and turning the default branch red is not what
fixes an unapproved merge. The stacks stay unapplied and the scheduled drift run keeps
reporting them. Apply them with `terragrunt-apply: force` and an actor named in
`terragrunt-apply-operators`, or fix the branch protection that let the merge through.

With `terragrunt-apply-on-merge` off, which is the default, the same run reports
`Apply required before merge` exactly as it always has. `neutral` is the better answer for a
commit nothing is waiting on, but it is still a different answer, so it is gated on the input:
a caller who opts into nothing keeps the conclusion they already have.

## `could not read the pull requests for <sha>`

Only reachable with `terragrunt-apply-on-merge: true`. The commit-to-pull-request lookup
failed, so the run cannot tell which pull request authorised the merge, which means it cannot
tell whether it was approved. It fails rather than guessing, but not before the check run and
every step output are published, so a required check is never left never reporting on that
commit. There is no plan comment on this path: the lookup is the thing that would have said
which thread to comment on. "Answered, and this commit came from no merged pull request" is a
different answer and is handled differently, which is the whole point of keeping the two
apart. Retry, or check the token has `pull-requests: read`.

Like the unreadable review list above, it fails only when there were pending changes it would
have applied: a merge whose stacks all plan clean reports success and warns, because refusing
to apply nothing is not a refusal. Under `terragrunt-apply: never` it only warns too, because
that mode never consults an approval.

## The log says `terragrunt-apply-on-merge is off, so a push plans and applies nothing`

Working as configured, and this is the default. A merge to the default branch plans the
affected stacks and applies none of them, which is what this target has always done. Set
`terragrunt-apply-on-merge: true` to have a merge that had an independent approval apply what
it merged.

## `terragrunt-pull-request: '<value>' is not a pull-request number`

Digits only. The value becomes a path segment in a GitHub API URL, so it is checked in the
action's first step, before the checkout, the tofu and terragrunt download and the assume-role.

## `could not read pull request #<n> from <owner/repo>`

`terragrunt-pull-request` names a pull request this run cannot see: a wrong number, or a token
without `pull-requests: read`. The run ends there, before any discovery, `init` or `plan`, so
nothing is half-applied and no state lock is taken.

## `the checked-out tree does not contain #<n>'s head commit <sha>`

A warning, not a failure. Tremvok never checks out a merge ref: it plans whatever is on disk,
and the `ref:` is your own `actions/checkout` step's business. This usually means
`terragrunt-pull-request` was set without `ref: refs/pull/<n>/merge` and `checkout: false`, so
the plan is of the default branch's code against that pull request's file list. It is a warning
because `checkout: false` with a partial tree is a legitimate choice.

## `<n> of <m> preflight endpoints are unreachable from this runner`

`terragrunt-preflight-urls` got no answer at all from those endpoints, which is DNS,
connection refused, a connect timeout, a TLS handshake failure or a proxy refusal. The line
above each one carries curl's own exit code, which says which: 6 DNS, 7 refused, 28 timeout,
35 or 60 TLS. The step also prints the runner's egress IP, which is what to add if the endpoint
is IP-allowlisted. This runs before the first plan on purpose: terragrunt buffers plan output
to a file, so the same failure without it is a silent wait until `terragrunt-timeout`.

A `401` or `403` is **not** a failure here, and an endpoint that passes has not proved your
credential works. This check only asks whether anything is listening.

## `terragrunt-preflight-urls line <n> carries credentials in the URL`

A line of the form `https://user:password@host/`. These URLs reach the run log, which is public
on a public repository, so the run refuses rather than probing it. The message names the line
by its index and shows the URL with the userinfo replaced; it never echoes the line, for the
same reason it refuses it. Put the credential where it belongs and probe the bare endpoint.
An unauthenticated `401` or `403` passes this check on purpose.

## `terragrunt-preflight-urls line <n> is not an http(s) URL`

One bare URL per line, `http://` or `https://`. A bare hostname is refused because curl would
guess a scheme and quietly probe something else. The line is named by index and not printed: a
value in the wrong input is the value most likely to be a secret pasted somewhere it does not
go.

## The log says `the saved plan for <stack> has gone stale`

State moved between the plan and the apply. The run re-plans and applies the newer plan rather
than refusing, and says so. `PLAN SOURCE:` in the log names which plan actually ran. If you need
the reviewed plan or nothing, re-run the whole job so plan and apply are adjacent again.

With `terragrunt-hold-destroys` on, or on a stack held to its `terragrunt-plan-pin`, a stack that
still has changes fails instead, because the newer plan is one nobody read. Two merges close together
can do this to one stack. Apply it by name with `terragrunt-stacks` and `terragrunt-apply: force` on
a run from the default branch. Don't re-run the old job: it plans its own commit, which may be older
than what is now merged.

## The check run says `Plan differs from its pin`

A stack the change reached directly has a `terragrunt-plan-pin` file, and the saved plan's summary
is not the one in it. The plan comment's `Plan pins` table shows both lines, and nothing was
applied. On a pull request, either the change does something its pin does not say, or the pin is
left over from an earlier change to the stack: fix whichever is wrong. After a merge, state has
moved since the pull request was reviewed, so read the new plan before doing anything. To apply it
anyway, name the stack with `terragrunt-stacks` and `terragrunt-apply: force`; the table still shows
the difference.

A plan that failed or cannot be read back, and a pin with no summary line, count as a difference.
The line must be the summary as tofu prints it: `No changes.`, not the sentence that follows it.

## A scheduled run finds nothing

Discovery maps changed files to stacks by path, and a change under `modules/` maps to nothing on
purpose: a module has no state of its own. Guessing which stacks use it is how a small module
tidy-up ends up planning the whole estate. `terragrunt-scope: all` plans everything.

## The check run says `No Terraform stacks affected` and the change was Terraform

Check where the changed file sits. A file inside a stack maps to that stack; a file above the
stacks maps to every stack beneath its own directory; a file under `modules/` or outside
`terragrunt-root` maps to nothing. [Which stacks a change
plans](../guides/terragrunt.md#which-stacks-a-change-plans) is the whole table.

Until this was fixed, only the first of those worked: a shared `root.hcl` has no enclosing
stack, so it mapped to nothing and the run published `No Terraform stacks affected` as a
success. The pull request merged green with every stack that includes that root unplanned. If
you are pinned to a release from before the fix, that is what you are seeing, and
`terragrunt-scope: all` is the workaround.

## A shared root plans more stacks than you expected

Working as intended. Every stack beneath a shared `root.hcl` includes it through
`find_in_parent_folders`, so changing it changes all of them, and a file directly in
`terragrunt-root` reaches every stack in the estate. Move the change lower if it should not
have that reach, or split the root.
