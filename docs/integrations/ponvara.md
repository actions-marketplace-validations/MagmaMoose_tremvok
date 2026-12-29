# Tremvok and Ponvara

<!-- sources: .github/workflows/security.yml, .github/workflows/release.yml,
     workers/docs-router/wrangler.toml -->

[Ponvara](https://docs.magmamoose.com/ponvara/) is the finding bus: it pulls security findings
from Dependency-Track and GitHub Advanced Security into DefectDojo, then files a GitHub issue
for each new one. Tremvok and Ponvara never call each other. The link is indirect: findings
about Tremvok's own code travel through DefectDojo and come back to Tremvok as issues. Ponvara
also publishes its docs with Tremvok.

Counterpart page: [Ponvara and Tremvok](https://docs.magmamoose.com/ponvara/integrations/tremvok/).

## How a finding about Tremvok becomes an issue in Tremvok

```mermaid
flowchart LR
    pr[Tremvok push to main] -->|chargate sbom job: CycloneDX SBOM| dt[(Dependency-Track<br/>project MagmaMoose/tremvok)]
    prq[Tremvok pull request] -->|chargate job: SARIF| dd[(DefectDojo<br/>product tremvok)]
    ghas[GitHub code scanning,<br/>Dependabot, secret scanning] -->|ponvara sync-github| dd2[(DefectDojo<br/>product MagmaMoose/tremvok)]
    dt -->|ponvara sync| dd2
    dd2 -->|ponvara push-issues| issue[Issue in MagmaMoose/tremvok<br/>labels ponvara, security]
    dd -->|push-issues, only with a product map entry| issue
```

| Hop | What crosses | Contract, from both repositories |
| --- | --- | --- |
| Tremvok to Dependency-Track | A CycloneDX SBOM on every push to `main` | Tremvok's `security.yml`, job `sbom`, runs [Chargate](chargate.md) with `sbom_only: 'true'`. The project name is Chargate's default, `MagmaMoose/tremvok`, tagged `repo:tremvok` and `sbom:source`. |
| Tremvok to DefectDojo | The full SARIF of every pull-request scan | Tremvok's `security.yml`, job `chargate`. The product is Chargate's default, `tremvok`. |
| Dependency-Track to DefectDojo | Each project's findings | Ponvara's `sync` reimports every active Dependency-Track project into a DefectDojo product with the project's name, so `MagmaMoose/tremvok`. |
| GitHub to DefectDojo | Code scanning, Dependabot and secret-scanning alerts | Ponvara's `sync-github`, when its `GITHUB_REPOS` or `GITHUB_ORG` setting covers Tremvok, into the product `MagmaMoose/tremvok`. |
| DefectDojo to Tremvok | One issue per new finding | Ponvara's `push-issues` files into the repository its product maps to: an `ISSUES_PRODUCT_MAP` entry, else the product name when it is `owner/repo`. So `MagmaMoose/tremvok` files into this repository by itself, and `tremvok` only with a map entry. |

Each issue Ponvara files carries:

- the label `ponvara`, plus `security` by default (`ISSUES_LABELS`);
- the marker `<!-- ponvara:finding=<key> -->`, which is how Ponvara avoids filing the same
  finding twice, open or closed;
- `<!-- ponvara:sla=<YYYY-MM-DD> -->` when DefectDojo has an SLA date for the finding.

By default Ponvara files findings of severity `High` and worse (`ISSUES_MIN_SEVERITY`), at most
20 new issues a run and 5 open Ponvara issues per repository. Nievah picks these issues up by
their label; that boundary is between Ponvara and Nievah.

Whether Ponvara's sync and push run, and which repositories they cover, is Ponvara's deployment
configuration, not code in either repository. This page describes the path a finding takes
when they do.

**To fix a finding**, fix it in Tremvok and let the next scan report it gone. Closing the issue
alone doesn't stop the finding: Ponvara never refiles a finding it already filed, but the
finding stays open in DefectDojo until a scan no longer reports it.

## Ponvara's docs

Ponvara publishes [its documentation](https://docs.magmamoose.com/ponvara/) through Tremvok's
`cloudflare-docs` target, as a public site. See
[the docs boundary every tool shares](index.md#the-docs-boundary-every-tool-shares).
