# Tremvok and Brimyr

<!-- sources: .github/workflows/quality.yml -->

[Brimyr](https://docs.magmamoose.com/brimyr/) is the quality gate: it runs a repository's own
tests and fails a pull request whose changed lines aren't covered. Tremvok doesn't call Brimyr
and Brimyr doesn't call Tremvok. They meet because Brimyr gates every Tremvok pull request, and
because Brimyr publishes its docs with Tremvok.

Counterpart page: [Brimyr and Tremvok](https://docs.magmamoose.com/brimyr/integrations/tremvok/).

## Brimyr gates Tremvok's pull requests

Tremvok's `.github/workflows/quality.yml` is provisioned by [Caldrith](caldrith.md). On every
pull request its `brimyr` job runs the `magmamoose/brimyr` action pinned by SHA (`v1.12.2` at
the time of writing):

```yaml
permissions:
  contents: read
  pull-requests: write
  id-token: write        # Brimyr's broker, so the comment comes from Brimyr's App

jobs:
  brimyr:                # the job name is the check name
    runs-on: ubuntu-latest
    steps:
      - uses: magmamoose/brimyr@<sha> # v1.12.2
        with:
          pr_comment: 'true'
          token_broker_url: <Brimyr's broker URL>
```

| Direction | What crosses | Contract |
| --- | --- | --- |
| Tremvok to Brimyr | The repository at the pull request's head | Brimyr does its own checkout at full depth, detects the test suite, installs its dependencies and runs it. Tremvok's pytest suite is configured in `pyproject.toml`. |
| Brimyr to Tremvok | A check and a comment | The `brimyr` check, failing when patch coverage is under `threshold` (`80` by default), and one patch-coverage comment that it updates in place. |

The `bats` shell tests that cover Tremvok's target adapters run in Tremvok's own CI
(`.github/workflows/ci.yaml`); the Brimyr workflow doesn't run them.

**When one side is missing.** Without `id-token: write` the broker exchange fails quietly and
the comment posts as `github-actions[bot]`; the gate itself still works. Without the workflow,
nothing measures patch coverage on a Tremvok pull request.

## Brimyr's docs

Brimyr publishes [its documentation](https://docs.magmamoose.com/brimyr/) through Tremvok's
`cloudflare-docs` target, as a public site. See
[the docs boundary every tool shares](index.md#the-docs-boundary-every-tool-shares).
