# How Tremvok fits with the other Magma Moose tools

<!-- sources: .github/workflows/release.yml, .github/workflows/security.yml,
     .github/workflows/quality.yml, .github/workflows/docs-site.yml, action.yml,
     scripts/deploy-gitops-pr.sh, scripts/deploy-kubernetes-preview.sh,
     workers/docs-router/wrangler.toml -->

Tremvok is the deploy step of the Magma Moose tool suite. The suite's tools are often called
the gems, after their names, and the [suite hub](https://docs.magmamoose.com/) lists them all.
Tremvok touches each of the other seven in two ways:

- **It's in their pipeline.** Every one of them publishes its documentation site with
  Tremvok's `cloudflare-docs` target, and two of them hand Tremvok work directly: Diatreme's
  releases start `gitops-pr`, and Nievah's preview label drives `kubernetes-preview`.
- **They're in its pipeline.** Tremvok's own repository runs Chargate, Brimyr and Diatreme,
  has those workflows provisioned by Caldrith, and its findings travel through DefectDojo to
  Ponvara.

```mermaid
flowchart LR
    caldrith[Caldrith] -->|provisions security.yml, quality.yml,<br/>release.yml, mkdocs.base.yml| tremvok
    chargate[Chargate] -->|chargate check + SARIF and SBOM| tremvok
    brimyr[Brimyr] -->|brimyr check + coverage comment| tremvok
    diatreme[Diatreme] -->|vX.Y.Z tag, floating v2 tag| tremvok
    diatreme -->|GitHub Release: release published event| gitops[tremvok gitops-pr]
    nievah[Nievah] -->|nievah/preview label| k8s[tremvok kubernetes-preview]
    k8s -->|GitHub deployment status + URL| nievah
    chargate -->|findings, product tremvok| dojo[(DefectDojo)]
    chargate -->|SBOM, project MagmaMoose/tremvok| dtrack[(Dependency-Track)]
    dtrack --> ponvara[Ponvara]
    ponvara -->|reimport| dojo
    dojo --> ponvara
    ponvara -->|issue labelled ponvara| tremvok
    tremvok[Tremvok cloudflare-docs] -->|docs site, index, capability.json| sites[docs.magmamoose.com/&lt;gem&gt;/]
    nievah & diatreme & chargate & brimyr & ponvara & caldrith & draventis -.->|docs.yml uses cloudflare-docs| tremvok
```

## One page per tool

| Tool | What it does | How it meets Tremvok |
| --- | --- | --- |
| [Diatreme](diatreme.md) | Releases: versions, tags, GitHub Releases, images | Cuts Tremvok's releases. Its GitHub Release starts `gitops-pr`, and its `deploy-paths` keeps a deploy PR from cutting a release. |
| [Nievah](nievah.md) | Agentic pull-request review and issue-to-merge automation | Its `nievah/preview` label is `kubernetes-preview`'s default, and its catalogue describes Tremvok to its planner. |
| [Chargate](chargate.md) | Security gate on pull requests | Runs on every Tremvok pull request as the `chargate` check. |
| [Brimyr](brimyr.md) | Quality and patch-coverage gate | Runs on every Tremvok pull request as the `brimyr` check. |
| [Caldrith](caldrith.md) | Repository settings and workflows as code | Provisions Tremvok's gate workflows and docs base. |
| [Ponvara](ponvara.md) | Finding bus into DefectDojo and GitHub issues | Files `ponvara` issues in Tremvok from its findings. |
| [Draventis](draventis.md) | Scheduled DAST into DefectDojo | Publishes its docs with Tremvok. No code link beyond that. |

All seven also publish their documentation with Tremvok's
[`cloudflare-docs` target](../guides/cloudflare-docs.md), so that boundary is described once,
below, rather than on every page.

## The docs boundary every tool shares

Each tool's `.github/workflows/docs.yml` calls Tremvok pinned by SHA (at the time of writing
`MagmaMoose/tremvok@67ac30cf940e2351c1e52b29f5b53625f7a4a0f0 # v2.20.3`) with these inputs:

```yaml
      - uses: MagmaMoose/tremvok@<sha> # v2.x.y
        with:
          target: cloudflare-docs
          checkout: 'false'
          mode: auto
          cloudflare-config: .docs-site/wrangler.toml
          cloudflare-docs-host: docs.magmamoose.com
          cloudflare-docs-index-bucket: magmamoose-docs-index
          cloudflare-docs-require-access: 'False'   # 'True' for nievah and caldrith
          pr-comment: 'false'
          cloudflare-api-token: ${{ secrets.CLOUDFLARE_API_TOKEN }}
          cloudflare-account-id: ${{ secrets.CLOUDFLARE_ACCOUNT_ID }}
```

What crosses it:

| From the tool to Tremvok | From Tremvok to the tool |
| --- | --- |
| `mkdocs.yml` with `INHERIT: mkdocs.base.yml`, `docs/`, `.markdownlint.jsonc` | A strict build and markdownlint as the Docs check on every pull request |
| `.docs-site/wrangler.toml`, a Worker named `docs-<repo>` | The site at `https://docs.magmamoose.com/<repo>/` on a push to the default branch |
| `capability.json` at the root, when the tool is a house tool | `index/<repo>.json` and `capability/<repo>.json` in the `magmamoose-docs-index` R2 bucket, which the docs MCP server reads |

The router in Tremvok's `workers/docs-router/wrangler.toml` holds one service binding per
public site: `BRIMYR`, `CHARGATE`, `DIATREME`, `DRAVENTIS`, `PONVARA` and `TREMVOK`, each bound
to `docs-<repo>`. `caldrith` and `nievah` are private: their deploys set
`cloudflare-docs-require-access` and refuse to publish until a Cloudflare Access application
covers their path, so the router has no binding for them yet. Both names are already in
`PRIVATE_SITES`, which keeps a bound private site off the public landing page, `/llms.txt` and
the sitemap index.

When Tremvok's build fails, that tool's Docs check is red and nothing is published; the last
published site keeps serving. When a tool's site Worker isn't bound in the router, its path
returns `404` while its own build stays green.
