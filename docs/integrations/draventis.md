# Tremvok and Draventis

<!-- sources: workers/docs-router/wrangler.toml, .github/workflows/docs-site.yml -->

[Draventis](https://docs.magmamoose.com/draventis/) runs scheduled dynamic security scans (OWASP
ZAP and Nuclei) against sites that are already deployed, and sends the findings to DefectDojo.

The only link in code between the two is the docs site: Draventis publishes its documentation
with Tremvok's `cloudflare-docs` target, and the docs router in Tremvok's
`workers/docs-router/wrangler.toml` binds `DRAVENTIS` to the `docs-draventis` Worker. See
[the docs boundary every tool shares](index.md#the-docs-boundary-every-tool-shares).

Counterpart page: [Draventis and Tremvok](https://docs.magmamoose.com/draventis/integrations/tremvok/).

## Scanning what Tremvok deployed

Draventis scans the URLs listed in its own `targets.yaml` (or its Helm values), each with a
`policy`. Nothing in either repository connects a Tremvok deploy to a Draventis scan: Tremvok
doesn't register what it deployed, and Draventis doesn't read Tremvok's outputs or its
deployment records. If you want a site Tremvok deploys to be scanned, add its URL to
Draventis's targets yourself.

Keep `policy: baseline` for anything that serves production, a URL you'd put in `verify-url`
included. Draventis's `full` and `api` policies send active attacks and belong on a preview or
staging environment only.

Draventis's findings land in DefectDojo, where [Ponvara](ponvara.md) can turn them into issues.
