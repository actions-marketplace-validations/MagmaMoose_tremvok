# Publish an MkDocs site to Cloudflare Workers

<!-- sources: action.yml, scripts/deploy-cloudflare-docs.sh, scripts/access-covers.sh,
     scripts/publish-docs-index.sh, workers/docs-router/ -->

Build an MkDocs site with the same strict build as `github-pages`, and publish it to Cloudflare
Workers Static Assets under one shared hostname, each repository at its own path. This is how
every Magma Moose docs site is published, at `https://docs.magmamoose.com/<repo>/`, Tremvok's
own included (`.github/workflows/docs-site.yml`). At the end, a push to the default branch
publishes the site, and a pull request builds and checks it without publishing.

Before you start you need a Cloudflare account, an API token, and the router Worker in
`workers/docs-router/` deployed on your docs hostname. The three things to set up once are
listed under the workflow below.

## The workflow

The same strict MkDocs build as `github-pages`, published to Cloudflare Workers Static Assets
instead of GitHub Pages. The canonical address is `https://<host>/<repo>/`, and one hostname
serves every repository by path:

```yaml
permissions: { contents: read, pull-requests: write }

jobs:
  docs:
    runs-on: ubuntu-latest
    steps:
      - uses: MagmaMoose/tremvok@v2
        with:
          target: cloudflare-docs
          cloudflare-docs-host: docs.magmamoose.com
          cloudflare-api-token: ${{ secrets.CLOUDFLARE_API_TOKEN }}
          cloudflare-account-id: ${{ secrets.CLOUDFLARE_ACCOUNT_ID }}
```

One job, where `github-pages` needs two. That second job exists only because
`actions/deploy-pages` requires `pages: write` and the `github-pages` environment, which a
composite action cannot declare. Wrangler requires neither.

Three things have to exist before the first run:

1. **`site_url` is the canonical address.** Set it to `https://<host>/<repo>/`. MkDocs emits
   `<link rel="canonical">` and its sitemap from it, so leaving it pointed at the old host
   publishes absolute links to somewhere that is no longer the address.
2. **A `wrangler.toml` at your repository root.** Copy `workers/docs-site/wrangler.toml` and
   set `name` to `docs-<repo>`. It declares `[assets]` and, deliberately, no route and no
   `workers_dev` URL.
3. **A `[[services]]` block in the router's config**, binding `<REPO>` to `docs-<repo>`.
   Without it the router 404s your path. It's a quiet omission, since your own build stays green.

A pull request publishes nothing. These Workers carry no route and `workers_dev = false`, so
there is no disposable address a preview could be served from; the strict build is the check.
That is the same position `github-pages` is in, arrived at differently.

## Why the router uses a service binding

The site Workers are unreachable over HTTP. The router on `<host>` calls them through a
**service binding**, which is an in-process dispatch on Cloudflare's network rather than a
request on the wire. An HTTP proxy would need a public origin hostname for each site
(exactly what `workers_dev = false` exists to prevent), and proxying an Access-gated origin
would need the router to hold a service token, at which point Access is gating the router
rather than the person visiting.

## What the router serves itself

The host root is the router's own, so the fleet has one front door for people, crawlers and
agents:

| Path | What it is |
|---|---|
| `/` | A landing page listing every site, with its title and summary, or a `302` to your own documentation hub (below) |
| `/llms.txt` | An [llms.txt](https://llmstxt.org/) index linking each site's `llms.txt` and `llms-full.txt` |
| `/sitemap.xml` | A sitemap index of every site's `sitemap.xml` |
| `/robots.txt` | Allows everything, declares content signals, names the sitemap index |
| `/.well-known/security.txt` | The RFC 9116 security contact |
| `/.well-known/ai-catalog.json`, `/.well-known/api-catalog` | Pointers to the docs MCP server's card, for agent registries |
| `/.well-known/agent-skills/index.json` | A skill for the host and every public site's own, re-addressed from the root |
| `/webmcp.js` | The landing page's WebMCP tools: list the sites, search them, read a page, open a site |

A site's title and summary there are read from its own `llms.txt`, which the build writes
from `site_name` and `site_description`. Those two keys in your `mkdocs.yml` are what the
root says about your site, and the `[[services]]` block is the only thing to register.

The router also sets the security headers every response on the host carries, serves `.txt`
and `.md` as UTF-8, and answers `Accept: text/markdown` on a page with that page's
`index.md`, so a site Worker needs none of it.

If you keep a documentation hub elsewhere, such as a Docs page on your main site, set
`LANDING_REDIRECT` under `[vars]` in the router's `wrangler.toml` to its `https` URL. `/` then
answers a `302` there instead of serving the landing page, keeping the discovery `Link`
header. A client whose first media range is `text/markdown` still gets the index, and every
other path above is unchanged. Blank, or anything but an `https` URL, and `/` serves the
landing page. Set it only once that page is live: the redirect does not check. The landing
page's WebMCP tools go with it: a browser, a scanner's included, then reads the tools of the
page it was sent to, so that page needs its own for the host to pass `webMcp`.

## Keeping a private site private

`cloudflare-docs-require-access: true` makes the deploy ask Cloudflare which Access
applications exist and refuse to publish unless one actually covers `<host>/<repo>`:

```yaml
          cloudflare-docs-require-access: 'true'
```

"The site is behind Access" is otherwise a belief that nothing checks, falsified silently the
day an application is renamed or its domain edited. This is the one moment something can ask.

The API token needs the **`Access: Apps` read** permission for this. Cloudflare's "Edit
Cloudflare Workers" template does not include it, and a `403` is reported as *could not tell*
rather than as "nothing covers it". The two look alike in the response and collapsing them
would publish a private site while reporting that it checked.

The repository's name also belongs in `PRIVATE_SITES` in the router's `wrangler.toml`
before its `[[services]]` block lands. Access gates people, not the router's own reads over
the binding, so without it the public landing page, `/llms.txt` and the sitemap index would
list the site with the title and summary from its `llms.txt`.

## The docs corpus

The build already holds every page it just rendered, so it emits a machine-readable copy of
the site at no extra cost: `llms.txt` (a link index) and `llms-full.txt` (every page's text)
are written into the site before it is published, and a search index of every page is
generated beside it. On by default (`cloudflare-docs-index`), with no credentials and no
network.

The corpus is what the build rendered, not everything under `docs/`. A file the build left
out (`exclude_docs`, `draft_docs`) is not indexed, because its URL would 404; the step's log
names each one.

`llms.txt` links each page's markdown twin when the metadata step above wrote one, as
llmstxt.org asks, and the page itself otherwise. The search index always cites the page.

Name a bucket and a deploy also publishes that index to R2 as `index/<repo>.json`, which is
the corpus the documentation MCP servers read:

```yaml
          cloudflare-docs-index-bucket: magmamoose-docs-index
```

Only a deploy writes it, and only after the site itself deployed: there is one key per
repository, so a pull request would otherwise overwrite the shared corpus with an unmerged
branch, and an index published ahead of a failed deploy would cite pages nobody serves. The
token needs **R2 object write** on top of the Workers permissions. The upload is not
failure-isolated: a run that deployed the site and quietly failed to publish the index would
be green while every agent read the previous commit's documentation.

## Declare what your tool does

The same deploy can publish a `capability.json` from your repository root to the capability
registry beside the corpus. See [Declare what your tool does](capability-registry.md).

## Verify

After the first deploy, open `https://<host>/<repo>/`. The host root lists your site once the
router can reach it, and `https://<host>/<repo>/llms.txt` answers with the page index the build
wrote.

## If something goes wrong

Build errors are in
[Troubleshoot the docs, static-site and Worker targets](../troubleshooting/docs-and-sites.md#target-github-pages),
and they apply to this target too: both targets share the toolchain detection and the build.
