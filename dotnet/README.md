# Shortify for .NET

The library targets .NET 8 and uses System.Net.Http and System.Text.Json. In your server project, run

```sh
dotnet add package Shortify.Sdk
```

## Trusted backend

```csharp
using Shortify;

using var api = new ShortifyClient(Environment.GetEnvironmentVariable("SHORTIFY_SERVER_KEY")
    ?? throw new InvalidOperationException("Missing server key"));
var creation = await api.Links.CreateAsync(
    new NewLink("https://example.com/tea", "go.example.com") { Title = "Tea" },
    idempotencyKey: "catalog-tea-v1");
Console.WriteLine(creation.Data.ShortLink);
var report = await api.Analytics.LinkAsync(creation.Data.Id, new ReportOptions("7d", "human"));
Console.WriteLine(report.Data.Summary.TotalClicks);
```

Reuse a single client for the workspace. Dispose it at shutdown. Every method accepts a `CancellationToken` via `ct`. Set a trusted origin with `baseUrl` and a deadline with `timeout`. The default timeout is 10 seconds. Redirects are disabled.

## Operations

- `Links` and `DeepLinks` expose `CreateAsync`, `GetAsync`, `ListAsync`, `UpdateAsync` and `DeleteAsync`. Use `NewDeepLink("app_1", "tea") { Objects = new { screen = "product", sku = "tea" } }` for app-bound links. Delete is permanent.
- `UpdateAsync(id, new { Comments = (string?)null })` clears the note. Use exact JSON keys in dictionary payloads.
- `Domains.ListAsync` and `Domains.GetAsync` read workspace domains.
- `Analytics.LinkAsync`, `Analytics.AppAsync` and `Analytics.EventsAsync` return reports and paged exports. For list calls pass `new ListOptions(Cursor: prior.Pagination!.NextCursor)` with the same filters while `HasMore` is true. Use `ExportOptions` for raw events.
- `Events.TrackAsync(new CustomerEvent("purchase", LinkId: id, EventId: orderId, Properties: new { amount = 12.5 }))` and `Events.PublishAsync(events)` submit 1–50 events. Use opaque IDs.

Catch `ShortifyException` and inspect `Status`, `Code`, `RequestId`, `RetryAfter` (seconds) and `Details`. Caller cancellation propagates as `OperationCanceledException`. Reuse an idempotency key only for retries of an identical create. The SDK makes no automatic application-level retries.
