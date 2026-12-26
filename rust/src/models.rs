use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

/// Shortify returns a request ID on both success and failure.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Response<T> {
    pub data: T,
    pub request_id: String,
    pub pagination: Option<Pagination>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Pagination {
    pub limit: u32,
    pub next_cursor: Option<String>,
    pub has_more: bool,
}

#[derive(Debug, Default, Serialize)]
pub struct ListOptions {
    pub limit: Option<u32>,
    pub cursor: Option<String>,
    pub domain: Option<String>,
    pub search: Option<String>,
    pub tag: Option<String>,
    pub archived: Option<bool>,
    pub sort: Option<String>,
}

#[derive(Debug, Default, Serialize)]
pub struct AnalyticsOptions {
    pub range: Option<String>,
    pub traffic: Option<String>,
}

#[derive(Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportOptions {
    pub range: Option<String>,
    pub event_type: Option<String>,
    pub limit: Option<u32>,
    pub cursor: Option<String>,
}

/// Use fields for optional v1 parameters such as tags, title and tracking.
#[derive(Serialize)]
pub struct CreateLink {
    pub url: String,
    pub domain: String,
    #[serde(flatten)]
    pub fields: Map<String, Value>,
}

impl CreateLink {
    pub fn new(url: impl Into<String>, domain: impl Into<String>) -> Self {
        Self {
            url: url.into(),
            domain: domain.into(),
            fields: Map::new(),
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CreateDeepLink {
    pub app_id: String,
    pub key: String,
    #[serde(flatten)]
    pub fields: Map<String, Value>,
}

impl CreateDeepLink {
    pub fn new(app_id: impl Into<String>, key: impl Into<String>) -> Self {
        Self {
            app_id: app_id.into(),
            key: key.into(),
            fields: Map::new(),
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Link {
    pub id: String,
    pub url: String,
    pub title: String,
    pub key: String,
    pub domain: String,
    pub short_link: String,
    pub link_type: String,
    pub deep_link_app_id: Option<String>,
    pub objects: Option<Map<String, Value>>,
    pub clicks: u64,
    pub bot_clicks: u64,
    pub password_protected: bool,
    pub archived: bool,
    pub created_at: String,
    pub updated_at: String,
    pub expires_at: Option<String>,
    pub expired_url: Option<String>,
    pub comments: Option<String>,
    pub last_clicked: Option<String>,
    pub last_bot_clicked_at: Option<String>,
    pub desktop_override_url: Option<String>,
    pub android_override_url: Option<String>,
    pub ios_override_url: Option<String>,
    pub tags: Vec<Value>,
    pub tracking: Option<Value>,
    pub social_preview: Option<Value>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DeleteResult {
    pub id: String,
    pub deleted: bool,
    pub already_deleted: bool,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Domain {
    pub id: String,
    pub domain: String,
    pub verified: bool,
    pub primary: bool,
    pub archived: bool,
    pub created_at: String,
    pub updated_at: String,
    pub dns_status: String,
    pub tls_status: String,
    pub routing_provider: String,
    pub certificate_expires_at: Option<String>,
    pub last_checked_at: Option<String>,
    pub provisioning_error: Option<String>,
    pub placeholder: Option<String>,
    pub expired_url: Option<String>,
    pub not_found_url: Option<String>,
}

#[derive(Debug, Serialize, Clone)]
pub enum EventContext {
    #[serde(rename = "linkId")]
    Link(String),
    #[serde(rename = "clickId")]
    Click(String),
    #[serde(rename = "attributionId")]
    Attribution(String),
}

#[derive(Debug, Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct Event {
    pub name: String,
    #[serde(flatten)]
    pub context: EventContext,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub event_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub session_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub install_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub external_user_id: Option<String>,
    #[serde(skip_serializing_if = "Map::is_empty")]
    pub properties: Map<String, Value>,
}

impl Event {
    pub fn new(name: impl Into<String>, context: EventContext) -> Self {
        Self {
            name: name.into(),
            context,
            event_id: None,
            session_id: None,
            install_id: None,
            external_user_id: None,
            properties: Map::new(),
        }
    }
}

#[derive(Debug, Deserialize)]
pub struct EventReceipt {
    pub accepted: Vec<AcceptedEvent>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AcceptedEvent {
    pub event_id: String,
    pub status: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Report {
    pub summary: Summary,
    pub customer_events: Vec<Value>,
    pub timeseries: Vec<Value>,
    pub recent_events: Vec<Value>,
    pub launch_view_metrics: Value,
    pub top_links: Option<Vec<Value>>,
    /// Breakdown arrays, keyed by v1 field name, and future report extensions.
    #[serde(flatten)]
    pub breakdowns: Map<String, Value>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Summary {
    pub human_clicks: u64,
    pub bot_clicks: u64,
    pub total_clicks: u64,
    pub unique_visitors: u64,
    pub last_activity_at: Option<String>,
    pub launch_view_impressions: u64,
    pub launch_view_auto_open_attempts: u64,
    pub launch_view_primary_clicks: u64,
    pub launch_view_secondary_clicks: u64,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RawEvent {
    pub event_id: String,
    pub link_id: String,
    pub project_id: String,
    pub domain: String,
    pub link_key: String,
    pub link_type: String,
    pub deep_link_app_id: String,
    pub event_type: String,
    pub occurred_at: String,
    pub is_bot: bool,
    pub response_kind: String,
    pub country: String,
    pub region: String,
    pub city: String,
    pub platform: String,
    pub sdk_event_name: String,
    pub sdk_event_id: String,
    pub session_id: String,
    pub click_id: String,
    pub attribution_id: String,
    pub install_id: String,
    pub external_user_hash: String,
    pub customer_event_properties: Map<String, Value>,
}
