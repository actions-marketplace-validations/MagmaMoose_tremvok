# Record deployments in the Tremvok API

<!-- sources: action.yml, scripts/record-deployment.sh, terraform/README.md -->

Keep a history of every deployment, and send Slack and Teams notifications without a webhook
URL in every repository. The API is optional: leave `api-url` empty and nothing calls it.

## Set it up

Only needed for deployment history, or for notifications that do not put a webhook URL in
every repository.

Deploying it is described in
[terraform/README.md](https://github.com/MagmaMoose/tremvok/blob/main/terraform/README.md);
the short version is that the module needs an artifact bucket, two SSM parameters written by
hand, and `allowed_owners` set to the GitHub owners you actually control. Then add
`api-url:` to the action and `permissions: id-token: write`. The repository stores nothing.

## Verify

After the first deploy of any new wiring:

```bash
curl -si https://your-site/ | head -1        # the site answers
```

and for the API, a **real signed POST**, not a `GET /healthz`. A health check passing proves
the function imported; it proves nothing at all about the write path, the table, or the IAM
policy. The LocalStack smoke suite exists to make that distinction cheap to test.

## Reference

The endpoints, the OIDC model and the storage schema are in the [API reference](../api.md), and
the service's settings in [Configuration](../configuration.md).
