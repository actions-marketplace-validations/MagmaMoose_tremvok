# Tremvok and Chargate

<!-- sources: .github/workflows/security.yml, .markdownlint.jsonc, action.yml -->

[Chargate](https://docs.magmamoose.com/chargate/) is the security gate: it scans a pull request
and fails it only on findings the pull request introduces. Tremvok doesn't call Chargate and
Chargate doesn't call Tremvok. They meet because Chargate gates every Tremvok pull request, and
because Chargate publishes its docs with Tremvok.

Counterpart page: [Chargate and Tremvok](https://docs.magmamoose.com/chargate/integrations/tremvok/).

## Chargate gates Tremvok's pull requests

Tremvok's `.github/workflows/security.yml` is provisioned by [Caldrith](caldrith.md). It runs
the `magmamoose/chargate` action pinned by SHA (`v2.11.80` at the time of writing) in two jobs:

| Job | When | Inputs | What comes out |
| --- | --- | --- | --- |
| `chargate` | `pull_request` | `defectdojo_url`, `defectdojo_token`, `dependency_track_url`, `dependency_track_api_key` | The `chargate` check on the pull request, a comment authored by Chargate's App, and the full SARIF imported into DefectDojo under the product `tremvok` (the default `defectdojo_product`, the repository's name) |
| `sbom` | `push` to `main` | `sbom_only: 'true'`, `fetch_depth: '1'`, `dependency_track_url`, `dependency_track_api_key` | A CycloneDX SBOM uploaded to Dependency-Track as the project `MagmaMoose/tremvok` (the default `dependency_track_project_name`) |

The DefectDojo and Dependency-Track addresses come from the organisation variables
`MM_DEFECTDOJO_URL` and `MM_DEPENDENCYTRACK_URL`, and the keys from the secrets
`MM_DEFECTDOJO_API_KEY` and `MM_DEPENDENCYTRACK_API_KEY`. The workflow needs
`id-token: write` so Chargate can trade the run's OIDC token at its broker for an App token;
without it the comment would come from `github-actions[bot]`.

Those two sinks are where [Ponvara](ponvara.md) picks Tremvok's findings up.

**When one side is missing.** A Tremvok pull request without the `chargate` check is a
pull request without a security gate; nothing in Tremvok's own CI replaces it. With the
DefectDojo or Dependency-Track variables unset, Chargate still gates the pull request and
uploads nothing.

## Markdown lint is Tremvok's, not Chargate's

Chargate runs MegaLinter, but its `security` flavour carries no markdown linter. So the
markdownlint config Caldrith provisions (`.markdownlint.jsonc`) is run by Tremvok's docs targets
(`pages-markdownlint`, on by default), over `docs/**/*.md` and `README.md`, before the build. A
markdownlint failure shows on a pull request as the Docs check, not as `chargate`.

## Chargate's docs

Chargate publishes [its documentation](https://docs.magmamoose.com/chargate/) through Tremvok's
`cloudflare-docs` target, as a public site. See
[the docs boundary every tool shares](index.md#the-docs-boundary-every-tool-shares).
