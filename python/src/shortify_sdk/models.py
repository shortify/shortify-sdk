"""Typed v1 results. Returned objects preserve Shortify's JSON field names."""

from dataclasses import dataclass
from typing import Any, Generic, Literal, NotRequired, TypedDict, TypeVar

T = TypeVar("T")
Properties = dict[str, str | float | bool]
Fields = dict[str, Any]
Range = Literal["24h", "7d", "30d", "90d"]
Traffic = Literal["human", "bots", "all"]


@dataclass(frozen=True, slots=True)
class Pagination:
    limit: int
    next_cursor: str | None
    has_more: bool


@dataclass(frozen=True, slots=True)
class Response(Generic[T]):
    data: T
    request_id: str
    pagination: Pagination | None = None


class Link(TypedDict):
    id: str
    title: str
    url: str
    domain: str
    key: str
    shortLink: str
    linkType: Literal["SHORTLINK", "DEEPLINK"]
    deepLinkAppId: str | None
    createdAt: str
    updatedAt: str
    clicks: int
    botClicks: int
    comments: str | None
    objects: Fields | None
    tags: list[dict[str, str]]
    passwordProtected: bool
    archived: bool
    expiresAt: str | None
    expiredUrl: str | None
    lastClicked: str | None
    lastBotClickedAt: str | None
    tracking: Fields | None
    socialPreview: Fields | None
    desktopOverrideUrl: str | None
    androidOverrideUrl: str | None
    iosOverrideUrl: str | None


class LinkFields(TypedDict, total=False):
    title: str
    tags: list[str]
    comments: str | None
    objects: Fields | None
    password: str | None
    expires_at: str | None
    expired_url: str | None
    tracking: Fields | None
    social_preview: Fields | None
    platform_overrides: Fields
    desktop_override_url: str | None
    android_override_url: str | None
    ios_override_url: str | None


class Patch(LinkFields, total=False):
    key: str
    domain: str
    url: str


class Domain(TypedDict):
    id: str
    domain: str
    verified: bool
    primary: bool
    archived: bool
    createdAt: str
    updatedAt: str
    routingProvider: str
    dnsStatus: str
    tlsStatus: str
    certificateExpiresAt: str | None
    lastCheckedAt: str | None
    provisioningError: str | None
    placeholder: str | None
    expiredUrl: str | None
    notFoundUrl: str | None


class DeleteResult(TypedDict):
    id: str
    deleted: bool
    alreadyDeleted: bool


class EventFields(TypedDict, total=False):
    link_id: str
    click_id: str
    attribution_id: str
    event_id: str
    external_user_id: str
    session_id: str
    install_id: str
    properties: Properties


class CustomerEvent(EventFields):
    name: str


class AcceptedEvent(TypedDict):
    eventId: str
    status: Literal["queued", "duplicate"]


class EventReceipt(TypedDict):
    accepted: list[AcceptedEvent]


class Summary(TypedDict):
    humanClicks: int
    uniqueVisitors: int
    totalClicks: int
    botClicks: int
    lastActivityAt: str | None
    launchViewImpressions: int
    launchViewAutoOpenAttempts: int
    launchViewPrimaryClicks: int
    launchViewSecondaryClicks: int


class Report(TypedDict):
    summary: Summary
    timeseries: list[Fields]
    customerEvents: list[Fields]
    recentEvents: list[Fields]
    launchViewMetrics: dict[str, int]
    topLinks: NotRequired[list[Fields]]
    deviceBreakdown: list[Fields]
    browserBreakdown: list[Fields]
    osBreakdown: list[Fields]
    geoBreakdown: list[Fields]
    geoCountryBreakdown: list[Fields]
    geoRegionBreakdown: list[Fields]
    geoCityBreakdown: list[Fields]
    geoCountryCityBreakdown: list[Fields]
    referrerBreakdown: list[Fields]
    campaignBreakdown: list[Fields]
    destinationBreakdown: list[Fields]


class RawEvent(TypedDict):
    eventId: str
    projectId: str
    linkId: str
    domain: str
    linkKey: str
    linkType: str
    deepLinkAppId: str
    occurredAt: str
    eventType: str
    responseKind: str
    isBot: bool
    country: str
    region: str
    city: str
    platform: str
    sdkEventName: str
    sdkEventId: str
    sessionId: str
    clickId: str
    attributionId: str
    installId: str
    externalUserHash: str
    customerEventProperties: dict[str, str]


class PageOptions(TypedDict, total=False):
    limit: int
    cursor: str


class DomainOptions(PageOptions, total=False):
    domain: str
    search: str
    archived: bool
    sort: str


class ListOptions(DomainOptions, total=False):
    tag: str


class ExportOptions(PageOptions, total=False):
    range: Range
    event_type: str


class ReportOptions(TypedDict, total=False):
    range: Range
    traffic: Traffic
