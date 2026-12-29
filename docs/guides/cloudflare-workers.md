# Deploy a Cloudflare Worker

<!-- sources: action.yml, scripts/deploy-cloudflare-workers.sh -->

Publish a Cloudflare Worker and its static assets with a pinned Wrangler. At the end, a push to
the default branch deploys the Worker to its routes, and each pull request uploads a preview
version on its own URL that takes no production traffic.

Before you start you need a Cloudflare API token minted from the **Edit Cloudflare Workers**
template, your account ID, and a `wrangler.toml` (or `wrangler.jsonc`) in the repository.

## The workflow

```yaml
permissions: { contents: read, pull-requests: write }

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7.0.1
      - run: npm run build                       # your build, not Tremvok's
      - uses: MagmaMoose/tremvok@v2
        with:
          target: cloudflare-workers
          artifact-path: dist                    # the Worker's asset directory
          cloudflare-api-token: ${{ secrets.CLOUDFLARE_API_TOKEN }}
          cloudflare-account-id: ${{ secrets.CLOUDFLARE_ACCOUNT_ID }}
```

Two secrets, and no GitHub permission for the deploy itself: Cloudflare doesn't need one, so
`pull-requests: write` is there only for the sticky preview comment. Mint the API token from
Cloudflare's **"Edit Cloudflare Workers"** template rather than a hand-picked permission list,
or the first deploy of a custom domain fails on a permission nobody thought to grant. Pass the
account id as a secret too.

**Your `wrangler.toml` (or `wrangler.jsonc`) stays authoritative.** It owns the asset
directory, the routes, custom domains and 404 handling, so what ships matches what's reviewed
in the repository. The inputs are overrides for the few things a workflow legitimately varies
between runs: `artifact-path` is passed as `--assets`, `cloudflare-worker-name` as `--name`,
`cloudflare-env` as `--env`, and `cloudflare-config` points at the file when it isn't where
Wrangler would look.

The mode decides which Wrangler command runs:

| Event | Mode | Wrangler |
|---|---|---|
| push to the default branch, or `workflow_dispatch` | `deploy` | `wrangler deploy`, live on the routes in your config |
| pull request | `preview` | `wrangler versions upload --preview-alias pr-<number>` |

**A preview takes no production traffic.** `versions upload` uploads the version and gives it
its own URL; it never moves the live routes, which a plain `deploy` would. The alias is the
pull request number, so the link in the comment is stable across pushes. A branch name isn't:
it changes, and it isn't always URL-safe.

## Validating a pull request without publishing it

A preview still runs the pull request's code with the Worker's real bindings. For a Worker
whose bindings reach data an unreviewed branch shouldn't run against (a private R2 bucket, a
production database), don't preview: dry-run the pull request instead.

```yaml
          dry-run: ${{ github.event_name == 'pull_request' }}
```

On this target a dry run is Wrangler's own `wrangler deploy --dry-run`: it bundles the Worker
and validates its configuration, uploads nothing, and calls no API, so it needs **no
credentials**. A fork's pull request, or a repository whose deploy token doesn't exist yet,
can still prove the Worker builds. A dry run that doesn't bundle fails the job.

## A binding is only real if Wrangler prints it

`cloudflare-verify-config` (on by default) runs that same dry run before every publish and
refuses to publish when Wrangler reports configuration it won't apply:

- **an unexpected field.** A misspelled `[[r2_bucket]]` is only a *warning*: Wrangler exits 0
  and deploys a Worker with no bucket, and nothing fails until a request needs it;
- **a binding an `--env` deploy doesn't inherit**, which Wrangler also only warns about.

The offending lines are printed. It costs one extra bundle per run; set
`cloudflare-verify-config: false` to publish anyway.

Leave `cloudflare-main` empty for an assets-only Worker, which is the shape that serves files
straight from the edge with no cold start, no code in the request path, and asset requests
that aren't billed as invocations. Set it to your entry point for a Worker that runs code, and
add `cloudflare-build-command` if that code needs bundling first.

Wrangler is pinned (`cloudflare-wrangler-version`, 4.114.0 by default), because the tool that
publishes to production isn't a floating dependency. The action installs Node 24 for it:
Wrangler 4 declares `engines.node >= 22`, and on 20 it installs cleanly and then refuses to
run.

## Verify

The run's `url` output is the preview's URL on a pull request. Add `verify-url` to make a
deploy fail unless the Worker answers with `verify-status`.

## If something goes wrong

See [Troubleshoot the docs, static-site and Worker targets](../troubleshooting/docs-and-sites.md#target-cloudflare-workers).
