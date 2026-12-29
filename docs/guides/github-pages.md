# Publish an MkDocs site to GitHub Pages

<!-- sources: action.yml, scripts/pages-detect.sh, scripts/gen_docs_seo.py,
     scripts/build-git-credentials.sh -->

Build an MkDocs site with a strict build and hand it to GitHub Pages. At the end your docs
publish on every push to the default branch, and every pull request runs the same build as a
check without publishing.

Before you start:

- An `mkdocs.yml` at the repository root (or under `working-directory`), and either a
  `uv.lock` with a `docs` dependency group or a `docs/requirements.txt`. That's how the action
  tells which toolchain installs MkDocs (`pages-toolchain`, `auto` by default).
- **Settings > Pages > Source** set to **GitHub Actions**.

## The workflow

`actions/deploy-pages` requires `pages: write` and the `github-pages` environment, and a
composite action can declare neither. So the action builds and stages the artifact, and a job
of yours publishes it. The environment name is fixed. GitHub creates `github-pages` when you
set the Pages source to "GitHub Actions", and `deploy-pages` expects that name, so this job
is boilerplate, not a decision:

```yaml
permissions: { contents: read }

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: MagmaMoose/tremvok@v2
        with:
          target: github-pages
          pages-strict: true

  deploy:
    needs: build
    if: github.event_name != 'pull_request'
    runs-on: ubuntu-latest
    permissions: { pages: write, id-token: write }
    environment:
      name: github-pages
      url: ${{ steps.deployment.outputs.page_url }}
    steps:
      - id: deployment
        uses: actions/deploy-pages@v5
```

There's nothing to set for a pull request. GitHub Pages has one site and no preview
destination, so publishing to it is publishing, and a pull request (which resolves to
`mode: preview`) builds and checks without staging an artifact. A dry run does the same. The
build is the check, and it can't publish by accident.

Set **Settings > Pages > Source** to **GitHub Actions** once per repository, if you haven't yet.

## Search, social and agent metadata

Both docs targets finish the build by giving every page the metadata MkDocs Material leaves
out. The step edits the built HTML, is on by default (`pages-seo`), and needs no credentials
and no network:

- **Its own meta description.** Material prints `site_description` on every page without a
  `description:` in its front matter, so a search engine sees one sentence repeated across
  the site. Each of those pages gets its first paragraph of prose instead, at most 155
  characters and unique across the site. Warnings, tables, code, lists and lines that are
  only links are skipped. The home page keeps `site_description`, and when its title is the
  bare site name, the lead clause of `site_description` joins it
  (`Tremvok - One GitHub Action for the whole deploy side`).
- **Open Graph and Twitter tags**, so a link pasted into Slack or LinkedIn unfurls as a card.
- **A JSON-LD graph**: the `WebSite` and its publisher on every page, and a `TechArticle`
  and a `BreadcrumbList` built from the nav on every page but the home page.
- **A markdown twin**: the page's source at `<page>/index.md` (the llmstxt.org convention),
  announced with `<link rel="alternate" type="text/markdown">`, its relative links resolved
  the way MkDocs resolves them for the HTML so they still work from where the twin lives.
  On `cloudflare-docs`, `llms.txt` links the twins.

Configure it under `extra.seo` in `mkdocs.yml`. `extra` is a dict, so it merges through
`INHERIT` and a shared base can set it once for every site. Every key is optional:

```yaml
extra:
  seo:
    locale: en_GB                  # og:locale, and inLanguage (en-GB) in the JSON-LD
    image:                         # the link-preview card
      url: https://www.example.com/og/card.png
      width: 1200
      height: 630
      alt: Example docs            # defaults to site_name
    publisher:                     # use the @id your own site's JSON-LD already has
      type: Organization
      id: https://www.example.com/#organization
      name: Example
      url: https://www.example.com/
      logo: https://www.example.com/logo.png
      same_as: [https://github.com/example]
    # author: the same shape; defaults to the publisher, then to site_author
    # twitter: "@handle"
```

A page keeps whatever it already has: a description that is not `site_description` (from
front matter or a hook of your own), Open Graph tags once `og:title` is present, Twitter
tags once `twitter:card` is, JSON-LD once any `application/ld+json` block is, and a twin or
twin link that exists already. The same rules make a second run change nothing.

Canonical links, `og:url` and the JSON-LD need an absolute address, which is `site_url`. On
`cloudflare-docs` the router address stands in when `site_url` is unset, and the step warns,
because MkDocs has then written no canonical links and an empty `sitemap.xml`.

## Agent readiness

A step after the metadata makes the site usable by AI agents, on by default
(`pages-agent-ready`) and configured under `extra.agents`: an Agent Skills index at
`/.well-known/agent-skills/index.json` with a skill that says what the site covers and how to
read and cite it, WebMCP tools on every page (search, read a page as markdown, list and open
pages), and an `/auth.md` for a site served at the root of its host. [Agent
readiness](../agent-readiness.md) has the details, and the steps a build cannot take for you: DNS
records, markdown negotiation on a host of your own, and OAuth for an MCP server.

## Installing a dependency from a private git repository

A docs build often pins its theme straight to a private repository:

```text
mkdocs-yourtheme @ git+https://git.example.invalid/your-org/theme.git@v1.1.2#subdirectory=theme
```

That clone is git's own, several processes below the action, so there is no flag to pass a
token on. `build-git-credentials` leaves one where git will find it, one
`<host> <username>:<token>` per line:

```yaml
      - uses: MagmaMoose/tremvok@v2
        with:
          target: github-pages
          build-git-credentials: |
            git.example.invalid  x-access-token:${{ steps.app-token.outputs.token }}
```

Each line becomes a `url.<credentialled>.insteadOf` rewrite carried in `GIT_CONFIG_COUNT` /
`GIT_CONFIG_KEY_n` / `GIT_CONFIG_VALUE_n`, which live in the job's environment and end with
the job. Requirements files keep pinning the plain URL, so they stay reviewable. Don't reach
for `git config --global` in a step of your own instead: a self-hosted runner is a shared,
long-lived machine, and a global rewrite leaves the token in `~/.gitconfig` for whatever runs
there next.

Write the username out, because the forges disagree about it: `x-access-token` goes with a
GitHub App installation token, `oauth2` with a GitLab one. Prefer a short-lived App token
(`actions/create-github-app-token`) over a personal access token: it expires within the hour
and it only reaches the repositories the installation was given.

`cloudflare-workers` takes the same input for the same reason: its build runs on the runner
too.

Every token is masked the moment it is read, and none is ever echoed. A line the action
refuses is named by its index and its host, and the host is only quoted when it looks like
one, because a bare token pasted onto a line would otherwise be printed into an annotation as
public as the repository.

## Verify

Open the URL the `deploy` job prints (`steps.deployment.outputs.page_url`). To make the run
check it for you, add `verify-url` with that address to the Tremvok step of a later run; it
fails the run on any status other than `verify-status` (`200` by default).

## If something goes wrong

The build errors this target prints are in
[Troubleshoot the docs, static-site and Worker targets](../troubleshooting/docs-and-sites.md#target-github-pages).
To publish to Cloudflare instead, with one job instead of two, see
[Publish an MkDocs site to Cloudflare Workers](cloudflare-docs.md).
