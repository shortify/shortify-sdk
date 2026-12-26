use serde_json::json;
use shortify::*;
use std::time::Duration;

#[tokio::test]
async fn scope_and_validation() {
    assert!(Shortify::new("pk_live_test").is_err());
    assert!(Shortify::new("sk_live_").is_err());
    assert!(Shortify::new("sk_web_").is_err());
    assert!(
        Shortify::with_options("sk_live_test", "http://example.org", Duration::from_secs(1))
            .is_err()
    );
    let api = Shortify::new("sk_web_test").unwrap();
    assert!(api.links().get("../deep-links").await.is_err());
    assert!(api.publish(&[]).await.is_err());
}

#[tokio::test]
async fn http_contract() -> std::result::Result<(), Error> {
    let Ok(origin) = std::env::var("SHORTIFY_MOCK_URL") else {
        return Ok(());
    };
    let api = Shortify::with_options("sk_live_test", &origin, Duration::from_secs(5))?;
    let mut query = ListOptions {
        limit: Some(2),
        search: Some("A + B/東京".into()),
        archived: Some(false),
        ..Default::default()
    };
    let page = api.links().list(&query).await?;
    assert_eq!(page.request_id, "req_1");
    assert!(page.data[1].objects.is_none());
    query.cursor = page.pagination.unwrap().next_cursor;
    assert!(api.links().list(&query).await?.data.is_empty());
    let input = CreateLink::new("https://example.com/item", "go.example.com");
    let link = api.links().create(&input, Some("create-1")).await?.data;
    assert_eq!(
        api.links().get(&link.id).await?.data.short_link,
        "https://go.example.com/offer"
    );
    let patch = json!({"comments":null});
    api.links().update(&link.id, &patch).await?;
    assert!(api.links().delete(&link.id).await?.data.deleted);
    let mut input = CreateDeepLink::new("app_1", "offer");
    input.fields.insert("objects".into(), json!({"sku":"A1"}));
    let deep = api
        .deep_links()
        .create(&input, Some("create-2"))
        .await?
        .data;
    assert_eq!(
        api.deep_links().list(&Default::default()).await?.data[0].id,
        deep.id
    );
    api.deep_links().get(&deep.id).await?;
    api.deep_links().update(&deep.id, &patch).await?;
    api.deep_links().delete(&deep.id).await?;
    api.domains().list(&Default::default()).await?;
    assert!(api.domains().get("dom_1").await?.data.verified);
    let options = AnalyticsOptions {
        range: Some("30d".into()),
        traffic: Some("bots".into()),
    };
    assert_eq!(
        api.analytics()
            .link("link_1", &options)
            .await?
            .data
            .summary
            .total_clicks,
        9
    );
    api.analytics().app("app_1", &Default::default()).await?;
    let export = ExportOptions {
        event_type: Some("customer_event".into()),
        ..Default::default()
    };
    assert_eq!(
        api.analytics().events(&export).await?.data[0].sdk_event_name,
        "purchase"
    );
    let mut event = Event::new("purchase", EventContext::Link(link.id));
    event.event_id = Some("sale-1".into());
    event.properties.insert("amount".into(), json!(12.5));
    event.properties.insert("trial".into(), json!(false));
    assert_eq!(
        api.publish(&[event.clone(), event]).await?.data.accepted[1].status,
        "duplicate"
    );
    let error = api.links().get("limited").await.unwrap_err();
    assert_eq!(error.status, Some(429));
    assert_eq!(error.code, "rate_limited");
    assert_eq!(error.request_id.as_deref(), Some("req_1"));
    assert_eq!(error.retry_after, Some(7));
    assert_eq!(
        api.links().get("redirect").await.unwrap_err().status,
        Some(307)
    );
    assert_eq!(
        api.links().get("broken").await.unwrap_err().code,
        "invalid_response"
    );
    Ok(())
}
