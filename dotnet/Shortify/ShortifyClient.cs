using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Shortify;

/// <summary>Reusable server client. Dispose at application shutdown.</summary>
public sealed class ShortifyClient : IDisposable
{
    private readonly HttpClient http;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly JsonSerializerOptions OmitNull = new(Json)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };
    private sealed record Failure(string Code, string Message, JsonElement? Details);
    private sealed record Envelope(bool? Success, JsonElement Data, string? RequestId, Pagination? Pagination, Failure? Error);

    public Links<NewLink> Links { get; }
    public Links<NewDeepLink> DeepLinks { get; }
    public Domains Domains { get; }
    public Analytics Analytics { get; }
    public Events Events { get; }

    public ShortifyClient(string serverKey, string baseUrl = "https://api.shortify.com", TimeSpan? timeout = null)
    {
        if (string.IsNullOrEmpty(serverKey) || !Regex.IsMatch(serverKey, @"\Ask_(live|web)_[!-~]+\z"))
            throw new ArgumentException("Expected a Shortify Server API Key.");
        if (!Uri.TryCreate(baseUrl, UriKind.Absolute, out var uri) || uri.Host.Length == 0 ||
            !(uri.Scheme == "https" || uri.Scheme == "http" && uri.IsLoopback) ||
            uri.UserInfo.Length != 0 || uri.PathAndQuery != "/" || uri.Fragment.Length != 0)
            throw new ArgumentException("Use an HTTPS origin or an HTTP loopback address.");
        if (timeout <= TimeSpan.Zero) throw new ArgumentOutOfRangeException(nameof(timeout));
        http = new HttpClient(new SocketsHttpHandler
        {
            AllowAutoRedirect = false,
            UseCookies = false,
            PooledConnectionLifetime = TimeSpan.FromMinutes(5)
        })
        {
            BaseAddress = new Uri(uri, "/v1/"),
            Timeout = timeout ?? TimeSpan.FromSeconds(10)
        };
        http.DefaultRequestHeaders.Add("api-key", serverKey);
        http.DefaultRequestHeaders.Add("X-Shortify-Sdk-Name", "shortify-dotnet");
        http.DefaultRequestHeaders.Add("X-Shortify-Sdk-Version", "0.1.0");
        http.DefaultRequestHeaders.Add("Accept", "application/json");
        Links = new(this, "links");
        DeepLinks = new(this, "deep-links");
        Domains = new(this);
        Analytics = new(this);
        Events = new(this);
    }

    public void Dispose() => http.Dispose();

    internal static string Id(string id) =>
        Regex.IsMatch(id, @"\A[A-Za-z0-9_-]+\z") ? id : throw new ArgumentException("Invalid resource ID.");

    private static string Query(object? filters)
    {
        if (filters is null) return "";
        var values = JsonSerializer.SerializeToElement(filters, OmitNull).EnumerateObject()
            .Select(pair => pair.Name + "=" + Uri.EscapeDataString(pair.Value.ValueKind == JsonValueKind.String
                ? pair.Value.GetString()! : pair.Value.GetRawText()));
        var query = string.Join("&", values);
        return query.Length == 0 ? "" : "?" + query;
    }

    internal async Task<Response<T>> Send<T>(HttpMethod method, string path, CancellationToken ct,
        object? body = null, object? query = null, string? idempotencyKey = null) where T : class
    {
        using var request = new HttpRequestMessage(method, path + Query(query));
        if (idempotencyKey is not null)
        {
            if (!Regex.IsMatch(idempotencyKey, @"\A[!-~]{1,255}\z")) throw new ArgumentException("Invalid idempotency key.");
            request.Headers.Add("Idempotency-Key", idempotencyKey);
        }
        if (body != null) request.Content = JsonContent.Create(body, options: method == HttpMethod.Patch ? Json : OmitNull);
        var status = 0;
        string? requestId = null;
        long? retry = null;
        try
        {
            using var response = await http.SendAsync(request, ct).ConfigureAwait(false);
            status = (int)response.StatusCode;
            if (response.Headers.TryGetValues("X-Request-Id", out var ids)) requestId = ids.FirstOrDefault();
            if (response.Headers.RetryAfter?.Delta is { } delay) retry = (long)delay.TotalSeconds;
            var result = await response.Content.ReadFromJsonAsync<Envelope>(Json, ct).ConfigureAwait(false);
            requestId = result?.RequestId ?? requestId;
            if (result?.Success == false && result.Error is { } error)
                throw new ShortifyException(error.Code, error.Message, status, requestId, retry, error.Details);
            if (!response.IsSuccessStatusCode || result?.Success != true || string.IsNullOrWhiteSpace(requestId)
                || result.Data.ValueKind is not (JsonValueKind.Array or JsonValueKind.Object)
                || result.Data.ValueKind == JsonValueKind.Array && result.Pagination is null)
                throw new JsonException();
            return new(result.Data.Deserialize<T>(Json) ?? throw new JsonException(), requestId, result.Pagination);
        }
        catch (JsonException)
        {
            throw new ShortifyException("invalid_response", "Invalid Shortify response.", status, requestId, retry);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new ShortifyException("timeout", "Shortify request timed out.");
        }
        catch (HttpRequestException)
        {
            throw new ShortifyException("transport_error", "Shortify request failed.");
        }
    }
}

public sealed class Links<T> where T : LinkFields
{
    private readonly ShortifyClient api;
    private readonly string path;
    internal Links(ShortifyClient api, string path) => (this.api, this.path) = (api, path);

    public Task<Response<Link[]>> ListAsync(ListOptions? query = null, CancellationToken ct = default) =>
        api.Send<Link[]>(HttpMethod.Get, path, ct, query: query);
    public Task<Response<Link>> CreateAsync(T input, string? idempotencyKey = null, CancellationToken ct = default) =>
        api.Send<Link>(HttpMethod.Post, path, ct, input, idempotencyKey: idempotencyKey);
    public Task<Response<Link>> GetAsync(string id, CancellationToken ct = default) =>
        api.Send<Link>(HttpMethod.Get, path + "/" + ShortifyClient.Id(id), ct);
    public Task<Response<Link>> UpdateAsync(string id, object patch, CancellationToken ct = default) =>
        api.Send<Link>(HttpMethod.Patch, path + "/" + ShortifyClient.Id(id), ct, patch);
    /// <summary>Permanently deletes a link.</summary>
    public Task<Response<DeleteResult>> DeleteAsync(string id, CancellationToken ct = default) =>
        api.Send<DeleteResult>(HttpMethod.Delete, path + "/" + ShortifyClient.Id(id), ct);
}

public sealed class Domains
{
    private readonly ShortifyClient api;
    internal Domains(ShortifyClient api) => this.api = api;
    public Task<Response<Domain[]>> ListAsync(ListOptions? query = null, CancellationToken ct = default) =>
        api.Send<Domain[]>(HttpMethod.Get, "domains", ct, query: query is null ? null : query with { Tag = null });
    public Task<Response<Domain>> GetAsync(string id, CancellationToken ct = default) =>
        api.Send<Domain>(HttpMethod.Get, "domains/" + ShortifyClient.Id(id), ct);
}

public sealed class Analytics
{
    private readonly ShortifyClient api;
    internal Analytics(ShortifyClient api) => this.api = api;
    public Task<Response<Report>> LinkAsync(string id, ReportOptions? query = null, CancellationToken ct = default) =>
        api.Send<Report>(HttpMethod.Get, "analytics/links/" + ShortifyClient.Id(id), ct, query: query);
    public Task<Response<Report>> AppAsync(string id, ReportOptions? query = null, CancellationToken ct = default) =>
        api.Send<Report>(HttpMethod.Get, "analytics/deep-link-apps/" + ShortifyClient.Id(id), ct, query: query);
    public Task<Response<RawEvent[]>> EventsAsync(ExportOptions? query = null, CancellationToken ct = default) =>
        api.Send<RawEvent[]>(HttpMethod.Get, "analytics/events", ct, query: query);
}

public sealed class Events
{
    private readonly ShortifyClient api;
    internal Events(ShortifyClient api) => this.api = api;
    public Task<Response<EventReceipt>> TrackAsync(CustomerEvent item, CancellationToken ct = default) =>
        PublishAsync([item], ct);
    public Task<Response<EventReceipt>> PublishAsync(IReadOnlyList<CustomerEvent> events, CancellationToken ct = default)
    {
        if (events.Count is < 1 or > 50) throw new ArgumentException("Send 1 to 50 events.");
        if (events.Any(ev => string.IsNullOrWhiteSpace(ev.LinkId) && string.IsNullOrWhiteSpace(ev.ClickId)
                             && string.IsNullOrWhiteSpace(ev.AttributionId)))
            throw new ArgumentException("Each event requires link context.");
        return api.Send<EventReceipt>(HttpMethod.Post, "events", ct, new { events });
    }
}
