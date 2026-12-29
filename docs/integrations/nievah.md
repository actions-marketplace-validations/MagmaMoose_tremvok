# Tremvok and Nievah

<!-- sources: action.yml, scripts/deploy-kubernetes-preview.sh, examples/kubernetes-preview.yml,
     workers/docs-router/wrangler.toml -->

Nievah is the Magma Moose agent that reviews pull requests and takes issues through to a merge.
Its repository is private. Tremvok meets it in three places: a pull-request label that asks
for a preview, Nievah's catalogue of house tools, and Nievah's documentation site.

Counterpart page: [Nievah and Tremvok](https://docs.magmamoose.com/nievah/integrations/tremvok/)
(behind Cloudflare Access).

## The preview label

Tremvok's `kubernetes-preview` target follows the label `nievah/preview` by default
(`k8s-preview-label`). Nievah's change-tests design (its ADR-0044) has Nievah add that label to
its own pull request once the head commit's image is built, and wait for the deployment status
Tremvok reports.

| Direction | What crosses | Contract |
| --- | --- | --- |
| Nievah to Tremvok | A label on the pull request | `nievah/preview`, the default of `k8s-preview-label`. Tremvok ignores a pull request without it. |
| Tremvok to Nievah | A GitHub deployment and its status | Environment `preview-pr-<number>`, state `success` with `k8s-preview-url` as `environment_url` once the Flux Kustomization is `Ready` at the head SHA, `failure` after `k8s-preview-timeout` seconds (900 by default), and `inactive` when the label comes off or the pull request closes. |
| Tremvok to Nievah | The run's output | `k8s-preview-result` |

A repository's end-to-end workflow runs on `deployment_status` and reads
`github.event.deployment_status.environment_url`. That check is what Nievah's merge gate waits
for in the design.

Wiring on the Tremvok side is the workflow in
[Report a Kubernetes preview on the pull request](../guides/kubernetes-preview.md). Leave
`k8s-preview-label` at its default to work with Nievah, or set another label to drive previews
by hand.

**When one side is missing.** Without Nievah, anyone can add the label by hand and the preview
works the same way. Without Tremvok's workflow, the label does nothing: Flux may still build the
preview, but no deployment status is posted, so a suite triggered on `deployment_status` never
runs. Tremvok doesn't tear the preview down: the cluster deletes it when the label comes off or
the pull request closes, and Tremvok marks the deployment `inactive`.

The label step on Nievah's side is a design at the time of writing. Nievah's source doesn't add
`nievah/preview` yet, so today a person adds it.

## Nievah's catalogue and feature requests

Nievah's planner reads a hand-written catalogue of what each house tool owns, so it doesn't
propose building something a tool already does. Tremvok has an entry there
(`src/nievah/catalogue.py`, `id="tremvok"`). When a project needs a deploy capability that no
house tool has, the planner can file a feature request in `MagmaMoose/tremvok`.

That catalogue is separate from Tremvok's own [`capability.json`](../guides/capability-registry.md),
which the docs MCP server reads. When they disagree, `capability.json` and this repository's
code are right.

## Nievah's docs

Nievah's `.github/workflows/docs.yml` publishes its site with Tremvok's `cloudflare-docs` target
and `cloudflare-docs-require-access: 'True'`, so the deploy refuses unless a Cloudflare Access
application covers `docs.magmamoose.com/nievah`. `nievah` is in the router's `PRIVATE_SITES`.
See [the docs boundary every tool shares](index.md#the-docs-boundary-every-tool-shares).
