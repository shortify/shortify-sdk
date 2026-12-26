# Shortify for Ruby

Use a supported Ruby release with Net::HTTP and JSON. Add this line to your Gemfile and run `bundle install`.

```ruby
gem "shortify-sdk", require: "shortify"
```

For a standalone project, use `gem install shortify-sdk` and `require "shortify"`.

## Create a link

```ruby
require "shortify"

api = Shortify::Client.new(ENV.fetch("SHORTIFY_SERVER_KEY"))
link = api.links.create(
  url: "https://example.com/products/tea",
  domain: "go.example.com",
  idempotency_key: "catalog-tea-v1"
).data
puts link.fetch("shortLink")

api.links.each(limit: 50) { |row| puts row.fetch("id") }
```

The optional constructor keywords are `base_url:` and `timeout:` in seconds. Provide a new idempotency key for each logical create job. Results use `data`, `request_id` and `pagination`. JSON response keys are strings in their original casing.

## Operations

- `api.links` and `api.deep_links` support `create`, `get`, `list`, `each`, `update` and permanent `delete`. Use `api.deep_links.create(app_id: app_id, key: "tea", objects: { screen: "product", sku: "tea" })`. Clear a note with `api.links.update(id, comments: nil)`.
- `api.domains.get(id)`, `list` and `each` inspect workspace domains. The `each` enumerator follows cursors and stops on invalid pagination.
- `api.analytics.link(id, range: "7d")` and `api.analytics.app(id)` read reports. `api.analytics.events(event_type: "customer_event")` returns a page of raw events. Use `pagination["nextCursor"]` while `pagination["hasMore"]` is true.
- `api.events.track("purchase", link_id: id, event_id: order_id, properties: { amount: 12.5 })` sends one event. `api.events.publish(events)` accepts 1–50 entries.

Rescue `Shortify::Error` and inspect `code`, `status`, `request_id`, `retry_after` and `details`. Read the [API guide](https://github.com/shortify/shortify-sdk/blob/main/docs/api.md) before retrying writes.
