# Troubleshoot the docs, static-site and Worker targets

<!-- sources: scripts/pages-detect.sh, scripts/gen_docs_agents.py, scripts/deploy-s3-cloudfront.sh,
     scripts/deploy-lambda-zip.sh, scripts/deploy-cloudflare-workers.sh -->

Errors from the docs targets (`github-pages` and `cloudflare-docs`), `s3-cloudfront`,
`lambda-zip` and `cloudflare-workers`, quoted as the run prints them. Errors any target can hit,
such as input validation and AWS sign-in, are on the main
[Troubleshooting](../troubleshooting.md) page.

## `target: github-pages`

### `no uv.lock and no docs/requirements.txt — cannot tell how to install MkDocs`

Detection looks for `uv.lock` first, then the file named by `pages-requirements`. If your repo
has neither, set `pages-toolchain` to `uv` or `pip` explicitly.

### `pages-toolchain must be auto, uv or pip (got '<value>')`

The only three values. `auto` is the default and is right almost always: `uv.lock` in the tree
is the fact, and a caller restating it in config is one more thing that can disagree with the
repo.

### `no mkdocs.yml in <dir> — nothing to build`

`working-directory` doesn't point at the directory holding `mkdocs.yml`.

### The build passed but nothing was staged for the Pages deploy

Expected on a pull request, and there's no input to change it. GitHub Pages has one site and
no preview destination, so a run in `mode: preview` (which is what a pull request resolves to)
builds and checks without staging an artifact, and `dry-run: true` does the same. The run
summary says `staging a Pages artifact: false`; the log says `stage-pages=false`. On a push
to the default branch both say true.

If a push also staged nothing, check the job summary for a skip: a fork pull request and an
unwired repository both report one with a reason.

### `gen-docs-agents: site_name '<name>' gives no Agent Skills name`

The skill is named after `site_name`, lowercased, with every run of anything but letters and
digits turned into one hyphen, and a `site_name` with no Latin letter or digit in it leaves
nothing to name it by. Set `extra.agents.skill.name` to a name of `a-z`, `0-9` and single
hyphens. The rest of the agent-readiness step still runs; only the skill is left out.

### The published site has no `/.well-known/agent-skills/index.json`

Check that the step ran (`pages-agent-ready`, on by default) and that the site does not already
publish its own `/.well-known/agent-skills/`, which the step keeps whole. On `github-pages` the
Pages artifact includes dot-directories only while `pages-agent-ready` is on, because
`actions/upload-pages-artifact` leaves them out otherwise. On a host shared through the docs
router, a site's skill appears in the host's root index within five minutes of its deploy, the
time the router keeps what it last read from each site.

## `target: s3-cloudfront` and `target: lambda-zip`

### `artifact-path '<path>' is not a directory` / `is not a file` / `is empty`

The build step didn't produce what the deploy expects: a directory for `s3-cloudfront`, a `.zip`
for `lambda-zip`.

### `artifact-path '<path>' contains no files. Refusing to sync`

`s3-cloudfront` found the directory but no file in it, or only empty directories. Check that the
build ran in this job and wrote where `artifact-path` points.

!!! warning "The empty-directory refusal is deliberate"
    An empty build directory plus `aws s3 sync --delete` empties the live site and exits `0`.
    The refusal is what stands between a build that quietly produced nothing and an outage. Don't
    add a flag to override it.

### `Lambda reports CodeSha256 <a> but the artifact is <b>. The function is not running the package this run built.`

The update was accepted and the function is serving different code. Usually a concurrent deploy,
or an update that targeted a different function or alias. "The API accepted my request" is not
"the function runs my code", which is why this check exists.

### `No module named 'pydantic_core._pydantic_core'` on the first request

A cross-architecture package. The deploy succeeded because nothing loads the code until a request
arrives. `build_api_zip.py --arch` and the module's `architecture` must agree. See
[Configuration](../configuration.md#terraform-module-variables).

Unzipping the package on a macOS laptop and importing it fails the same way, and that one is
correct: the builder fetches Linux wheels for the function's architecture.

## `target: cloudflare-workers`

### `CLOUDFLARE_API_TOKEN is required` / `CLOUDFLARE_ACCOUNT_ID is required`

The log names the input that supplies each one, `cloudflare-api-token` and
`cloudflare-account-id`. Both are checked before anything is installed or built, so a missing
secret costs a second rather than a build. The usual cause is a fork pull request, which can't
read secrets, and which the preflight skip normally catches first.

Mint the token from Cloudflare's "Edit Cloudflare Workers" template rather than a hand-picked
permission list, or the first deploy of a custom domain fails on a permission nobody thought
to grant. `WRANGLER_VERSION is required` is the same guard: you blanked
`cloudflare-wrangler-version`, and the tool that publishes to production is not a floating
dependency.

### `artifact-path '<path>' is not a directory`

`artifact-path` is the Worker's asset directory for this target, passed to Wrangler as
`--assets`. Either the build step didn't run, or it wrote somewhere else. Leave the input empty
if the asset directory in your Wrangler config is the one you want.

### `artifact-path '<path>' has no files in it. Refusing to publish an empty asset directory over a site that is currently serving.`

The build produced nothing and the deploy would have replaced a working site with it. Same
refusal as the S3 target, for the same reason.

!!! warning "There is no flag to override this"
    A build that quietly produced nothing is indistinguishable from a successful one right up
    until the site is empty. The refusal is the only thing standing between the two.

### `preview mode needs a preview-alias`

`mode: preview` uploads a version under an alias, and the alias is what makes that version
reachable without touching production. It's `pr-<number>`, resolved from the event, so this
means preview mode with no pull request behind it: usually `mode: preview` forced on a push.
Let `mode: auto` resolve it, or run `mode: deploy`.

You normally hit the earlier form of the same problem first, `preview mode needs a
pull-request number or an explicit preview-alias`. The deploy step checks again anyway,
because a preview uploaded under no alias is a version nobody can reach.

### `unsupported mode '<mode>' for target cloudflare-workers (expected deploy or preview)`

`mode: rollback` is accepted by `s3-cloudfront` and `lambda-zip`, where it behaves exactly
like a deploy: it publishes whatever artifact you hand it. Point `artifact-path` (or
`lambda-version-label`) at the older build and it re-publishes that. What no target does
is look up deployment history and pick the previous version for you. `terragrunt`,
`ansible` and `cloudflare-workers` refuse the mode outright rather than pretend.

### `wrangler exited <n>`

Wrangler's own failure, and its output is above the message in the log. The code is
Wrangler's own, not `tee`'s: `pipefail` is set for exactly this, so a failed publish can't
report success. The two that aren't obvious from the output are a token that authenticates but
lacks a permission (mint it from the "Edit Cloudflare Workers" template), and a route or custom
domain already claimed by another Worker, which fails at the bind after a successful upload.
