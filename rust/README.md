# Shortify for Rust

An asynchronous backend client built on Reqwest with rustls, Tokio and Serde. Add these dependencies to Cargo.toml using a current stable Rust toolchain.

```toml
[dependencies]
shortify = "0.2.1"
tokio = { version = "1", features = ["macros", "rt-multi-thread"] }
serde_json = "1"
```

## Create a short link

```rust
use shortify::{CreateLink, Shortify};

#[tokio::main]
async fn main() -> std::result::Result<(), Box<dyn std::error::Error>> {
    let key = std::env::var("SHORTIFY_SERVER_KEY")?;
    let api = Shortify::new(&key)?;
    let input = CreateLink::new("https://example.com/products/tea", "go.example.com");
    let result = api.links().create(&input, Some("catalog-tea-v1")).await?;
    println!("{}", result.data.short_link);
    Ok(())
}
```

Use one client across tasks. `Shortify::with_options(&key, origin, Duration::from_secs(10))` sets a trusted API origin and deadline. Persist one idempotency key per create operation or pass `None` to omit it.

## Deep links and events

```rust
use serde_json::json;
use shortify::{CreateDeepLink, Event, EventContext};

let mut input = CreateDeepLink::new("app_1", "tea");
input.fields.insert("objects".into(), json!({"screen": "product", "sku": "tea"}));
let link = api.deep_links().create(&input, Some("offer-tea-v1")).await?.data;
let mut event = Event::new("item_selected", EventContext::Link(link.id));
event.event_id = Some("evt_m93ad".into());
api.track(&event).await?;
```

- `links()` and `deep_links()` support `create`, `list`, `get`, `update` and permanent `delete`. Pass `&json!({"comments": null})` to `update` to clear a field. `domains()` exposes `get` and `list`.
- Start with `ListOptions::default()`. While `pagination.has_more` is true, copy `pagination.next_cursor` to `options.cursor` without changing the filters.
- Use `api.analytics().link(id, &options)` or `app` with `AnalyticsOptions`. Use `events` with `ExportOptions` for raw analytics. Use `api.publish(&events)` for a batch of 1–50 events.
- `shortify::Error` exposes `code`, `status`, `request_id`, `retry_after` and `details`. The optional retry delay is in seconds.

The SDK does not follow redirects or retry writes. See [API and error behavior](https://github.com/shortify/shortify-sdk/blob/main/docs/api.md) in the source checkout.
