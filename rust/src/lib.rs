//! Async Shortify v1 server client. Reuse one client across Tokio tasks.
//! A request never follows redirects or silently retries a write.
mod models;
pub use models::*;
use reqwest::{
    header::{HeaderMap, HeaderValue, ACCEPT, RETRY_AFTER},
    Client, Method, RequestBuilder, Url,
};
use serde::{de::DeserializeOwned, Serialize};
use serde_json::{json, Value};
use std::{fmt, marker::PhantomData, time::Duration};

pub type Result<T> = std::result::Result<Response<T>, Error>;

#[derive(Debug)]
pub struct Error {
    pub status: Option<u16>,
    pub code: String,
    pub message: String,
    pub request_id: Option<String>,
    pub retry_after: Option<u64>,
    pub details: Option<Box<Value>>,
}

impl Error {
    fn new(code: &str, message: &str) -> Self {
        Self {
            status: None,
            code: code.to_owned(),
            message: message.to_owned(),
            request_id: None,
            retry_after: None,
            details: None,
        }
    }

    fn transport(error: reqwest::Error) -> Self {
        if error.is_timeout() {
            Self::new("timeout", "Shortify request timed out")
        } else {
            Self::new("transport_error", "Shortify request failed")
        }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{} ({})", self.message, self.code)
    }
}
impl std::error::Error for Error {}

#[derive(Clone)]
pub struct Shortify {
    http: Client,
    base: Url,
}

fn id(input: &str) -> std::result::Result<&str, Error> {
    if input.is_empty()
        || !input
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err(Error::new("invalid_id", "Invalid resource ID"));
    }
    Ok(input)
}

impl Shortify {
    pub fn new(key: &str) -> std::result::Result<Self, Error> {
        Self::with_options(key, "https://api.shortify.com", Duration::from_secs(10))
    }

    pub fn with_options(
        key: &str,
        origin: &str,
        timeout: Duration,
    ) -> std::result::Result<Self, Error> {
        let invalid = || Error::new("invalid_config", "Use an HTTPS origin and positive timeout");
        let base = Url::parse(origin).map_err(|_| invalid())?;
        let local = matches!(base.host_str(), Some("localhost" | "127.0.0.1" | "[::1]"));
        if !(base.scheme() == "https" || (local && base.scheme() == "http"))
            || base.path() != "/"
            || !base.username().is_empty()
            || base.password().is_some()
            || base.query().is_some()
            || base.fragment().is_some()
            || timeout.is_zero()
        {
            return Err(invalid());
        }
        let invalid_key = || Error::new("invalid_key", "Expected a Server API Key");
        if !["sk_live_", "sk_web_"]
            .iter()
            .any(|prefix| key.len() > prefix.len() && key.starts_with(prefix))
            || !key.bytes().all(|b| b.is_ascii_graphic())
        {
            return Err(invalid_key());
        }
        let mut token = HeaderValue::from_str(key).map_err(|_| invalid_key())?;
        token.set_sensitive(true);
        let mut headers = HeaderMap::new();
        headers.insert("api-key", token);
        headers.insert(ACCEPT, HeaderValue::from_static("application/json"));
        headers.insert(
            "x-shortify-sdk-name",
            HeaderValue::from_static("shortify-rust"),
        );
        headers.insert(
            "x-shortify-sdk-version",
            HeaderValue::from_static(env!("CARGO_PKG_VERSION")),
        );
        let http = Client::builder()
            .default_headers(headers)
            .timeout(timeout)
            .redirect(reqwest::redirect::Policy::none())
            .retry(reqwest::retry::never())
            .build()
            .map_err(Error::transport)?;
        Ok(Self { http, base })
    }

    pub fn links(&self) -> Links<'_, CreateLink> {
        Links::new(self, "links")
    }
    pub fn deep_links(&self) -> Links<'_, CreateDeepLink> {
        Links::new(self, "deep-links")
    }
    pub fn domains(&self) -> Domains<'_> {
        Domains(self)
    }
    pub fn analytics(&self) -> Analytics<'_> {
        Analytics(self)
    }

    pub async fn publish(&self, events: &[Event]) -> Result<EventReceipt> {
        if !(1..=50).contains(&events.len()) {
            return Err(Error::new("invalid_events", "Send 1 to 50 events"));
        }
        send(
            self.request(Method::POST, "events")
                .json(&json!({"events": events})),
        )
        .await
    }

    pub async fn track(&self, event: &Event) -> Result<EventReceipt> {
        self.publish(std::slice::from_ref(event)).await
    }

    fn request(&self, method: Method, path: &str) -> RequestBuilder {
        let mut url = self.base.clone();
        url.set_path(&format!("/v1/{path}"));
        self.http.request(method, url)
    }
}

async fn send<T: DeserializeOwned>(builder: RequestBuilder) -> Result<T> {
    let response = builder.send().await.map_err(Error::transport)?;
    let status = response.status();
    let headers = response.headers();
    let mut failure = Error {
        status: Some(status.as_u16()),
        request_id: headers
            .get("x-request-id")
            .and_then(|s| s.to_str().ok())
            .map(str::to_owned),
        retry_after: headers
            .get(RETRY_AFTER)
            .and_then(|s| s.to_str().ok())
            .and_then(|s| s.parse().ok()),
        ..Error::new("invalid_response", "Invalid Shortify response")
    };
    let bytes = response.bytes().await.map_err(Error::transport)?;
    let Ok(mut envelope) = serde_json::from_slice::<Value>(&bytes) else {
        return Err(failure);
    };
    if let Some(id) = envelope["requestId"].as_str() {
        failure.request_id = Some(id.to_owned());
    }
    if envelope["success"] == false {
        let err = &mut envelope["error"];
        if let (Some(code), Some(message)) = (err["code"].as_str(), err["message"].as_str()) {
            failure.code = code.to_owned();
            failure.message = message.to_owned();
            failure.details = err.get_mut("details").map(|v| Box::new(v.take()));
        }
        return Err(failure);
    }
    if !status.is_success()
        || envelope["success"] != true
        || (envelope["data"].is_array() && !envelope["pagination"].is_object())
    {
        return Err(failure);
    }
    serde_json::from_value(envelope).map_err(|_| failure)
}

pub struct Links<'a, Create> {
    api: &'a Shortify,
    path: &'static str,
    input: PhantomData<Create>,
}

impl<'a, Create: Serialize> Links<'a, Create> {
    fn new(api: &'a Shortify, path: &'static str) -> Self {
        Self {
            api,
            path,
            input: PhantomData,
        }
    }

    pub async fn list(&self, query: &ListOptions) -> Result<Vec<Link>> {
        send(self.api.request(Method::GET, self.path).query(query)).await
    }

    pub async fn get(&self, link_id: &str) -> Result<Link> {
        send(
            self.api
                .request(Method::GET, &format!("{}/{}", self.path, id(link_id)?)),
        )
        .await
    }

    pub async fn create(&self, data: &Create, idempotency_key: Option<&str>) -> Result<Link> {
        let mut request = self.api.request(Method::POST, self.path).json(data);
        if let Some(key) = idempotency_key {
            if !(1..=255).contains(&key.len()) || !key.bytes().all(|b| b.is_ascii_graphic()) {
                return Err(Error::new(
                    "invalid_idempotency_key",
                    "Invalid idempotency key",
                ));
            }
            request = request.header("idempotency-key", key);
        }
        send(request).await
    }

    /// Omit unchanged fields. Use JSON null to clear nullable fields.
    pub async fn update(&self, link_id: &str, patch: &Value) -> Result<Link> {
        if !patch.is_object() {
            return Err(Error::new("invalid_patch", "Pass a JSON object"));
        }
        send(
            self.api
                .request(Method::PATCH, &format!("{}/{}", self.path, id(link_id)?))
                .json(patch),
        )
        .await
    }

    /// Permanently deletes the link.
    pub async fn delete(&self, link_id: &str) -> Result<DeleteResult> {
        send(
            self.api
                .request(Method::DELETE, &format!("{}/{}", self.path, id(link_id)?)),
        )
        .await
    }
}

pub struct Domains<'a>(&'a Shortify);

impl Domains<'_> {
    pub async fn list(&self, query: &ListOptions) -> Result<Vec<Domain>> {
        send(self.0.request(Method::GET, "domains").query(query)).await
    }
    pub async fn get(&self, domain_id: &str) -> Result<Domain> {
        send(
            self.0
                .request(Method::GET, &format!("domains/{}", id(domain_id)?)),
        )
        .await
    }
}

pub struct Analytics<'a>(&'a Shortify);

impl Analytics<'_> {
    pub async fn link(&self, link_id: &str, query: &AnalyticsOptions) -> Result<Report> {
        send(
            self.0
                .request(Method::GET, &format!("analytics/links/{}", id(link_id)?))
                .query(query),
        )
        .await
    }
    pub async fn app(&self, app_id: &str, query: &AnalyticsOptions) -> Result<Report> {
        send(
            self.0
                .request(
                    Method::GET,
                    &format!("analytics/deep-link-apps/{}", id(app_id)?),
                )
                .query(query),
        )
        .await
    }
    pub async fn events(&self, query: &ExportOptions) -> Result<Vec<RawEvent>> {
        send(self.0.request(Method::GET, "analytics/events").query(query)).await
    }
}
