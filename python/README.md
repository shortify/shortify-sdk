# Shortify for Python

Use this Python 3.11+ package in a trusted backend. It has no runtime dependencies.

```sh
python -m pip install shortify-sdk
```

The distribution is `shortify-sdk` and the import is `shortify_sdk`. To install a local checkout, run `python -m pip install ./python` from the repository root.

## Create a link and record an event

Set `SHORTIFY_SERVER_KEY` in the server's environment. Replace the example domain with a domain available to your workspace. Generate an operation ID once and persist it with the job if it may be retried.

```python
import os
from uuid import uuid4
from shortify_sdk import Shortify, ShortifyError

api = Shortify(os.environ["SHORTIFY_SERVER_KEY"], timeout=10)
operation_id = str(uuid4())
try:
    result = api.links.create(
        "https://example.com/catalog/tea",
        domain="go.example.com",
        title="Tea",
        tracking={"utmSource": "newsletter"},
        idempotency_key=operation_id,
    )
    print(result.data["shortLink"])
    receipt = api.events.track(
        "catalog_view", link_id=result.data["id"], event_id=operation_id,
        properties={"item": "tea", "in_stock": True},
    )
    print(receipt.data["accepted"][0]["status"])
except ShortifyError as error:
    print(error.status, error.code, error.request_id, error.retry_after)
    raise
```

## Route a mobile user

Create the link on your backend. The mobile app uses its own **App API Key** to read the returned metadata. Only put public routing information in `objects`.

```python
deep = api.deep_links.create(
    app_id=os.environ["SHORTIFY_APP_ID"],
    key="tea",
    objects={"screen": "product", "sku": "tea"},
)
print(deep.data["shortLink"])
```

## Read and update

```python
for link in api.links.iter_all(tag="newsletter", limit=50):
    print(link["shortLink"])

page = api.domains.list(archived=False)
if page.pagination and page.pagination.next_cursor:
    second = api.domains.list(archived=False, cursor=page.pagination.next_cursor)

api.links.update(result.data["id"], comments=None)
report = api.analytics.link(result.data["id"], range="30d", traffic="human")
print(report.data["summary"]["totalClicks"])
```

| Resource | Methods |
| --- | --- |
| `links`, `deep_links` | `create`, `list`, `iter_all`, `get`, `update`, `delete` |
| `domains` | `list`, `iter_all`, `get` |
| `analytics` | `link`, `app`, `events`, `iter_events` |
| `events` | `track`, `publish` with a sequence of 1–50 event dictionaries |

Use snake_case for keyword arguments and event keys. Nested objects and returned dictionaries keep v1 field names. A patch sends explicit `None` as JSON null. **Delete is permanent**. An event needs a `link_id`, `attribution_id` or `click_id`. Use an opaque `event_id` for retries.

Calls are synchronous, with a 10-second socket timeout and no automatic retries or redirects. In an async service, use `await asyncio.to_thread(api.links.get, link_id)` for blocking I/O. Cancelling the awaiting task cannot undo a write. Responses expose `data`, `request_id` and optional `pagination`. Errors use status 0 for network failures. Honor `retry_after` in seconds. Supply an HTTPS origin without a path using `base_url` for a trusted proxy. HTTP is limited to loopback tests.
