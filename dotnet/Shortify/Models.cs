using System.Text.Json;
using System.Text.Json.Serialization;

namespace Shortify;

public sealed record Response<T>(T Data, string RequestId, Pagination? Pagination);
public sealed record Pagination(int Limit, string? NextCursor, bool HasMore);

public sealed class ShortifyException : Exception
{
    public int Status { get; }
    public string Code { get; }
    public string? RequestId { get; }
    public long? RetryAfter { get; }
    public JsonElement? Details { get; }

    internal ShortifyException(string code, string message, int status = 0, string? requestId = null,
        long? retryAfter = null, JsonElement? details = null) : base(message)
    {
        Status = status;
        Code = code;
        RequestId = requestId;
        RetryAfter = retryAfter;
        Details = details;
    }
}

public abstract record LinkFields
{
    public string? Title { get; init; }
    public object? Objects { get; init; }
    public string[]? Tags { get; init; }
    public string? Comments { get; init; }
    public string? Password { get; init; }
    public string? ExpiresAt { get; init; }
    public string? ExpiredUrl { get; init; }
    public object? Tracking { get; init; }
    public string? DesktopOverrideUrl { get; init; }
    public string? AndroidOverrideUrl { get; init; }
    public string? IosOverrideUrl { get; init; }
    public object? PlatformOverrides { get; init; }
    public object? SocialPreview { get; init; }
}

public sealed record NewLink(string Url, string Domain, string? Key = null) : LinkFields;
public sealed record NewDeepLink(string AppId, string Key, string? Url = null) : LinkFields;
public sealed record ListOptions(int? Limit = null, string? Cursor = null, string? Search = null,
    string? Domain = null, string? Tag = null, bool? Archived = null, string? Sort = null);
public sealed record ReportOptions(string? Range = null, string? Traffic = null);
public sealed record ExportOptions(string? EventType = null, string? Range = null, int? Limit = null, string? Cursor = null);
public sealed record Tag(string Id, string Name, string Color);
public sealed record Link(string Id, string Title, string Url, string Domain, string Key, string ShortLink,
    string LinkType, string? DeepLinkAppId, JsonElement? Objects, Tag[] Tags, string? Comments,
    bool PasswordProtected, bool Archived, long Clicks, long BotClicks, string CreatedAt, string UpdatedAt,
    string? LastClicked, string? LastBotClickedAt, string? ExpiresAt, string? ExpiredUrl, JsonElement? Tracking,
    string? DesktopOverrideUrl, string? AndroidOverrideUrl, string? IosOverrideUrl, JsonElement? SocialPreview);
public sealed record DeleteResult(string Id, bool Deleted, bool AlreadyDeleted);
public sealed record Domain(string Id, string DomainName, bool Verified, bool Primary, bool Archived, string CreatedAt,
    string UpdatedAt, string DnsStatus, string TlsStatus, string RoutingProvider, string? CertificateExpiresAt,
    string? LastCheckedAt, string? ProvisioningError, string? Placeholder, string? ExpiredUrl, string? NotFoundUrl)
{
    [JsonPropertyName("domain")]
    public string DomainName { get; init; } = DomainName;
}

public sealed record CustomerEvent(string Name, string? LinkId = null, string? ClickId = null,
    string? AttributionId = null, string? EventId = null, object? Properties = null, string? SessionId = null,
    string? InstallId = null, string? ExternalUserId = null);
public sealed record AcceptedEvent(string EventId, string Status);
public sealed record EventReceipt(AcceptedEvent[] Accepted);
public sealed record RawEvent(string EventId, string ProjectId, string LinkId, string Domain, string LinkKey,
    string LinkType, string DeepLinkAppId, string OccurredAt, string EventType, string ResponseKind, bool IsBot,
    string Country, string Region, string City, string Platform, string SdkEventName, string SdkEventId,
    string SessionId, string ClickId, string AttributionId, string InstallId, string ExternalUserHash,
    Dictionary<string, string> CustomerEventProperties);

public sealed record Summary(long TotalClicks, long BotClicks, long HumanClicks, long UniqueVisitors,
    string? LastActivityAt, long LaunchViewImpressions, long LaunchViewAutoOpenAttempts,
    long LaunchViewPrimaryClicks, long LaunchViewSecondaryClicks);
public sealed record Report(Summary Summary, JsonElement[] Timeseries, JsonElement[] RecentEvents,
    JsonElement[] CustomerEvents, JsonElement[]? TopLinks, JsonElement LaunchViewMetrics)
{
    [JsonExtensionData]
    public Dictionary<string, JsonElement> Breakdowns { get; init; } = new();
}
