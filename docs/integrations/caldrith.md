# Tremvok and Caldrith

<!-- sources: mkdocs.yml, mkdocs.base.yml, .markdownlint.jsonc, .github/workflows/security.yml,
     .github/workflows/quality.yml, .github/workflows/release.yml, .github/workflows/docs-site.yml,
     workers/docs-router/wrangler.toml -->

Caldrith is the Magma Moose GitHub App that keeps repository settings and workflows as code. It
reads the organisation's declaration in `MagmaMoose/admin` and writes it into each repository.
Its repository is private. Caldrith doesn't run Tremvok and Tremvok doesn't run Caldrith; the
boundary is files Caldrith writes into Tremvok's repository, and Caldrith's own docs site.

Counterpart page: [Caldrith and Tremvok](https://docs.magmamoose.com/caldrith/integrations/tremvok/)
(behind Cloudflare Access).

## Files Caldrith provisions into Tremvok

Caldrith commits these to Tremvok's `main` as `caldrith[bot]`, with the message
`chore: provision required workflows (caldrith)`. Edit them in `MagmaMoose/admin`, not here: a
local edit is put back on Caldrith's next run.

| File | What it does in Tremvok |
| --- | --- |
| `.github/workflows/security.yml` | Runs [Chargate](chargate.md) on pull requests and the SBOM upload on pushes |
| `.github/workflows/quality.yml` | Runs [Brimyr](brimyr.md) on pull requests |
| `.github/workflows/release.yml` | Runs [Diatreme](diatreme.md) to release Tremvok and move the `v2` tag |
| `mkdocs.base.yml` | The shared MkDocs base: `site_url` (`https://docs.magmamoose.com/tremvok/`), theme, brand, markdown extensions, `extra.seo` |
| `.markdownlint.jsonc` | The markdown style the docs targets lint against |

Tremvok's `mkdocs.yml` starts with `INHERIT: mkdocs.base.yml` and declares no `theme:`,
`markdown_extensions:` or `plugins:` of its own. MkDocs replaces lists under `INHERIT` rather
than merging them, so a local list would drop everything the base provides. Tremvok's repo-shape
lint (`scripts/lint_docs.py`, `pages-lint`) fails a docs build whose `mkdocs.yml` inherits and
also declares `markdown_extensions:` or `plugins:`, in every repository that builds docs with
Tremvok.

Because Caldrith commits `mkdocs.base.yml` straight to `main`, Tremvok's
`.github/workflows/docs-site.yml` lists that file in its `paths` filter, so a new base reaches
the published site without waiting for an unrelated docs change.

**When one side is missing.** Without Caldrith, these files are ordinary files you maintain by
hand. A repository whose `mkdocs.yml` has no `INHERIT` line builds with its own settings and
gets none of the shared brand or `extra.seo` defaults.

## Caldrith's docs

Caldrith publishes its documentation through Tremvok's `cloudflare-docs` target with
`cloudflare-docs-require-access: 'True'`, so the deploy refuses unless a Cloudflare Access
application covers `docs.magmamoose.com/caldrith`. `caldrith` is in the router's
`PRIVATE_SITES`. See [the docs boundary every tool shares](index.md#the-docs-boundary-every-tool-shares).
