# API reference

<!-- sources: src/tremvok/api/app.py, src/tremvok/models.py, src/tremvok/oidc.py,
     src/tremvok/store.py -->

Optional. Leave the action's `api-url` empty and nothing here is called.

Base URL: whatever `terraform output api_url` reports, an API Gateway HTTP API endpoint in
production, a Lambda Function URL under LocalStack.

## Authentication

A **GitHub Actions OIDC token**, and nothing else. There is no API key to mint, store, rotate or
leak.

```http
authorization: Bearer <token minted for audience "tremvok">
```

The action does this for you (`record-deployment.sh`); a workflow only needs
`permissions: id-token: write`.

Verification, in order:

1. `alg` must be `RS256`. `none` and the HMAC algorithms are rejected before any signature work.
   With HS256, anyone holding the public key can sign their own token with it.
2. The signature must verify against the issuer's JWKS (fetched and cached per execution
   environment, refetched on an unknown `kid` so key rotation is a non-event).
3. `iss` must be a configured issuer, `aud` must match, `exp`/`nbf` must be current within 60
   seconds of clock skew.
4. `repository_owner` must be in `allowed_owners`, and must agree with `repository`.

**Step 4 is the one that matters.** GitHub issues an OIDC token to every repository on
github.com, so steps 1, 3 prove only that the caller is *a* GitHub Actions workflow. An empty
`allowed_owners` denies everything, which is the correct reading of "deployed without being told
who may use it".

### Pinned keys

Set `<parameter-prefix>/jwks-document` to a JWKS and the function verifies against it without
any outbound call to the issuer. That is how a GitHub Enterprise Server deployment behind
restricted egress works, and how the LocalStack harness has an issuer at all.

## Endpoints

### `GET /healthz`

No auth, no storage read. A health check that reads DynamoDB turns a throttled table into an
unhealthy service; this endpoint's only job is to say the function is warm and the package
imported, which, given a compiled `pydantic-core`, is a genuinely useful thing to know.

```json
{"status": "ok", "service": "tremvok", "version": "0.1.0"}
```

### `POST /v1/deployments`

```json
{
  "delivery_id": "18234:1:production:deploy",
  "environment": "production",
  "status": "success",
  "target": "s3-cloudfront",
  "mode": "deploy",
  "version": "1.4.0",
  "url": "https://magmamoose.com/",
  "commit": "0123456789abcdef",
  "run_url": "https://github.com/MagmaMoose/website/actions/runs/18234",
  "actor": "CalebSargeant",
  "verified": true,
  "duration_ms": 41200,
  "detail": null
}
```

`repository` is **not** a field. It comes from the token, which is what makes recording against
another repository inexpressible rather than merely rejected. `extra: "forbid"` means sending it
anyway is a `422`, not a silent drop.

`status` is one of `success`, `failure`, `skipped`, `rolled-back`. `target` is one of
`s3-cloudfront`, `lambda-zip`, `terragrunt`, `other`. The action sends its `target` input
unchanged, so a target outside this list (for example `github-pages`) gets a `422`, nothing is
stored, and the job still passes. `url` and `run_url` must be `http(s)`.
a notification renders them as links, and a `javascript:` URL in a chat card is a phishing
primitive. `detail` is an optional string (max 2000 characters) for a human-readable note about
the deployment.

Response:

```json
{"deployment_id": "9f2c…", "repository": "MagmaMoose/website",
 "recorded_at": "2026-08-19T07:41:22.104Z", "duplicate": false,
 "notified": {"slack": true, "teams": false}}
```

A repeat of the same `delivery_id` returns `200` with `duplicate: true` and sends nothing. It is
deliberately **not** a `409`: the caller retried a notify step, which is correct behaviour, and
a 4xx there would fail a job whose deploy succeeded.

`notified` lists every configured sink (`slack`, `teams`) and reports whether the POST succeeded.
Unconfigured sinks are absent from the map. A failed notification never fails the request.

### `GET /v1/deployments?environment=&limit=`

Query parameters:

| Parameter | Type | Default | Constraints | Description |
| --- | --- | --- | --- | --- |
| `environment` | string | none | max 100 chars | Filter to one environment. Omit to return records across all environments. |
| `limit` | integer | `20` | 1-100 | Maximum records to return. |

The calling repository's history, newest first. There is no `repository` parameter: you read
your own. Cross-repository reads are a dashboard feature and want a different credential than a
workflow token.

The `environment` filter runs over the newest 200 records of the repository (`history_scan_limit`,
not configurable), not over the whole history. A busy repository can return fewer than `limit`
records for an environment whose last deployment is older than that window. Duplicate rows for
one `delivery_id` are collapsed, so a record never appears twice.

### Errors

Every error body has a `detail` field. For a `422`, `detail` is a list of field errors.

| Status | Route | `detail` | Cause |
| --- | --- | --- | --- |
| `401` | both `/v1` routes | `missing bearer token` | No `Authorization` header, or it doesn't start with `Bearer` and a space. |
| `401` | both `/v1` routes | `unsupported token algorithm '<alg>'` | The token's `alg` isn't `RS256`. |
| `401` | both `/v1` routes | `token header has no kid` | The token header has no `kid`. |
| `401` | both `/v1` routes | `issuer published no key with kid '<kid>'` | No key in the issuer's JWKS, even after a refetch. |
| `401` | both `/v1` routes | `token signature does not verify` | The signature doesn't match the key. |
| `401` | both `/v1` routes | `unexpected token issuer '<iss>'` | `iss` isn't in `TREMVOK_OIDC_ISSUERS`. |
| `401` | both `/v1` routes | `token audience does not match` | `aud` doesn't contain `TREMVOK_OIDC_AUDIENCE`. |
| `401` | both `/v1` routes | `token has no exp` | The token has no `exp` claim. |
| `401` | both `/v1` routes | `token has expired` | `exp` is more than 60 seconds in the past. |
| `401` | both `/v1` routes | `token is not yet valid` | `nbf` is more than 60 seconds in the future. |
| `401` | both `/v1` routes | `repository and repository_owner claims disagree` | The token's `repository` and `repository_owner` claims don't match. |
| `403` | both `/v1` routes | `owner '<owner>' is not allowed to record deployments here` | `repository_owner` isn't in `TREMVOK_ALLOWED_OWNERS`, or the list is empty. |
| `422` | `POST` | list of field errors | The body has an unknown field (including `repository`), a value outside its enum or length limit, or a `url`/`run_url` that isn't `http(s)`. |
| `422` | `GET` | list of field errors | `limit` is outside 1 to 100, or `environment` is longer than 100 characters. |

The `401` and `403` split is deliberate. A `401` tells the action to fetch a new token, and that
doesn't help when the owner is simply not allowed, so an owner rejection is a `403`.

An unhandled exception, such as a failed DynamoDB call, returns `500`. The body doesn't say why,
so check the function's CloudWatch logs.

## Storage

One DynamoDB table, one partition per repository:

```text
pk = repo#<owner>/<name>   sk = dep#<recorded_at>#<deployment_id>   the record
pk = repo#<owner>/<name>   sk = dedup#<delivery_id>                 the idempotency token
```

Both carry `expires_at`, so nothing survives the retention window. Capacity is **provisioned**,
not on-demand: on-demand cannot be capped, and a table that can scale itself has no cost
ceiling.
