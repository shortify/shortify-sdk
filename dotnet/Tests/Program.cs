using Shortify;

static void Check(bool condition)
{
    if (!condition) throw new InvalidOperationException("SDK assertion failed.");
}

static void Reject(Action action)
{
    try { action(); }
    catch (ArgumentException) { return; }
    throw new InvalidOperationException("Expected local rejection.");
}

var origin = Environment.GetEnvironmentVariable("SHORTIFY_MOCK_URL") ?? throw new InvalidOperationException("Run the contract suite.");
Reject(() => new ShortifyClient("pk_live_test"));
Reject(() => new ShortifyClient("sk_live_test", "http://example.org"));
using var api = new ShortifyClient("sk_live_test", origin);
Reject(() => api.Links.GetAsync(".."));
Reject(() => api.Events.PublishAsync([]));
var query = new ListOptions(Limit: 2, Search: "A + B/東京", Archived: false);
var page = await api.Links.ListAsync(query);
Check(page.RequestId == "req_1" && page.Data[1].Objects is null);
Check((await api.Links.ListAsync(query with { Cursor = page.Pagination!.NextCursor })).Data.Length == 0);
var link = await api.Links.CreateAsync(new("https://example.com/item", "go.example.com"), "create-1");
Check((await api.Links.GetAsync(link.Data.Id)).Data.ShortLink == "https://go.example.com/offer");
var patch = new { Comments = (string?)null };
await api.Links.UpdateAsync(link.Data.Id, patch);
Check((await api.Links.DeleteAsync(link.Data.Id)).Data.Deleted);
var deep = await api.DeepLinks.CreateAsync(new("app_1", "offer") { Objects = new { sku = "A1" } }, "create-2");
await api.DeepLinks.ListAsync();
await api.DeepLinks.GetAsync(deep.Data.Id);
await api.DeepLinks.UpdateAsync(deep.Data.Id, patch);
await api.DeepLinks.DeleteAsync(deep.Data.Id);
await api.Domains.ListAsync();
Check((await api.Domains.GetAsync("dom_1")).Data.DomainName == "go.example.com");
var report = await api.Analytics.LinkAsync("link_1", new("30d", "bots"));
Check(report.Data.Summary.TotalClicks == 9);
await api.Analytics.AppAsync("app_1");
Check((await api.Analytics.EventsAsync(new("customer_event"))).Data[0].SdkEventName == "purchase");
var purchase = new CustomerEvent("purchase", LinkId: "link_1", EventId: "sale-1",
    Properties: new { amount = 12.5, trial = false });
var receipt = await api.Events.PublishAsync([purchase, purchase]);
Check(receipt.Data.Accepted[1].Status == "duplicate");
foreach (var (id, status) in new[] { ("limited", 429), ("broken", 200), ("redirect", 307) })
{
    try { await api.Links.GetAsync(id); throw new InvalidOperationException("Expected error."); }
    catch (ShortifyException error)
    {
        Check(error.Status == status && error.RequestId == "req_1");
        if (status == 429) Check(error.Code == "rate_limited" && error.RetryAfter == 7);
    }
}
using var cancel = new CancellationTokenSource();
cancel.Cancel();
try { await api.Links.GetAsync("slow", cancel.Token); throw new InvalidOperationException("Expected cancellation."); }
catch (OperationCanceledException) { }
Console.WriteLine(".NET HTTP tests passed");
