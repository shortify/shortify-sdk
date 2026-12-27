# Shortify for Go

The server SDK uses the Go 1.22+ standard library. From your application's module directory, run

```sh
go get github.com/shortify/shortify-sdk/go@v0.2.1
```

## Create a short link

```go
package main

import (
    "context"
    "fmt"
    "log"
    "os"
    "time"

    shortify "github.com/shortify/shortify-sdk/go"
)

func main() {
    api, err := shortify.New(os.Getenv("SHORTIFY_SERVER_KEY"))
    if err != nil { log.Fatal(err) }
    ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
    defer cancel()
    created, err := api.Links.Create(ctx, shortify.CreateLink{
        URL: "https://example.com/products/tea", Domain: "go.example.com",
    }, "catalog-tea-v1")
    if err != nil { log.Fatal(err) }
    fmt.Println(created.Data.ShortLink)
}
```

Reuse the client. Pass context to every operation. Use `shortify.NewWithConfig(key, shortify.Config{BaseURL: origin, Timeout: 10 * time.Second})` for custom configuration. The final create argument is the idempotency key. Use an empty string to omit it. Persist a unique key per job.

## Operations

- `api.Links` and `api.DeepLinks` expose `Create`, `List`, `Get`, `Update` and permanent `Delete`. Use `shortify.CreateDeepLink{AppID: appID, Key: "tea", LinkFields: shortify.LinkFields{Objects: shortify.Fields{"sku": "tea"}}}` for an app link. Use `shortify.Fields{"comments": nil}` to clear a note.
- `api.Domains.List(ctx, shortify.ListOptions{})` and `api.Domains.Get(ctx, id)` inspect domains. Set `opts.Cursor = *page.Pagination.NextCursor` only while `HasMore` is true and the next cursor is present. Keep the other filters fixed.
- `api.Analytics.Link(ctx, id, shortify.AnalyticsOptions{Range: "30d"})` and `api.Analytics.App` read reports. `api.Analytics.Events(ctx, shortify.ExportOptions{EventType: "customer_event"})` exports events.
- `api.Events.Track(ctx, shortify.Event{Name: "purchase", LinkID: id, EventID: orderID})` sends one event. `api.Events.Publish` accepts up to 50.

Use `var failure *shortify.Error` and `errors.As(err, &failure)` to access `Status`, `Code`, `RequestID`, `RetryAfter` and `Details`. Handle context deadlines separately. See the [API guide](../docs/api.md) for response and retry semantics.
