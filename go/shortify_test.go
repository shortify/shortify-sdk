package shortify

import (
	"context"
	"errors"
	"os"
	"testing"
)

func must[T any](s *Response[T], err error) *Response[T] {
	if err != nil {
		panic(err)
	}
	return s
}

func TestScope(t *testing.T) {
	if _, err := New("pk_live_test"); err == nil {
		t.Fatal("accepted public key")
	}
	if _, err := NewWithConfig("sk_live_test", Config{BaseURL: "http://example.org"}); err == nil {
		t.Fatal("accepted HTTP")
	}
	api, err := New("sk_web_legacy")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := api.Links.Get(context.Background(), ".."); err == nil {
		t.Fatal("accepted dot segment")
	}
	if _, err := api.Events.Publish(context.Background(), []Event{}); err == nil {
		t.Fatal("accepted empty batch")
	}
}

func TestContract(t *testing.T) {
	origin := os.Getenv("SHORTIFY_MOCK_URL")
	if origin == "" {
		t.Skip("Run via the contract suite")
	}
	api, err := NewWithConfig("sk_live_test", Config{BaseURL: origin})
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	options := ListOptions{Limit: 2, Search: "A + B/東京"}
	page := must(api.Links.List(ctx, options))
	if page.RequestID != "req_1" || page.Data[1].Objects != nil {
		t.Fatal("invalid first page")
	}
	options.Cursor = *page.Pagination.NextCursor
	if len(must(api.Links.List(ctx, options)).Data) != 0 {
		t.Fatal("invalid second page")
	}
	link := must(api.Links.Create(ctx, CreateLink{URL: "https://example.com/item", Domain: "go.example.com"}, "create-1")).Data
	if must(api.Links.Get(ctx, link.ID)).Data.ShortLink != "https://go.example.com/offer" {
		t.Fatal("link mismatch")
	}
	patch := Fields{"comments": nil}
	must(api.Links.Update(ctx, link.ID, patch))
	if !must(api.Links.Delete(ctx, link.ID)).Data.Deleted {
		t.Fatal("unexpected delete")
	}
	deep := must(api.DeepLinks.Create(ctx, CreateDeepLink{AppID: "app_1", Key: "offer",
		LinkFields: LinkFields{Objects: Fields{"sku": "A1"}}}, "create-2")).Data
	must(api.DeepLinks.List(ctx, ListOptions{}))
	must(api.DeepLinks.Get(ctx, deep.ID))
	must(api.DeepLinks.Update(ctx, deep.ID, patch))
	must(api.DeepLinks.Delete(ctx, deep.ID))
	must(api.Domains.List(ctx, ListOptions{}))
	if !must(api.Domains.Get(ctx, "dom_1")).Data.Verified {
		t.Fatal("domain mismatch")
	}
	report := must(api.Analytics.Link(ctx, link.ID, AnalyticsOptions{Range: "30d", Traffic: "bots"}))
	if report.Data.Summary.TotalClicks != 9 {
		t.Fatal("analytics mismatch")
	}
	must(api.Analytics.App(ctx, "app_1", AnalyticsOptions{}))
	events := must(api.Analytics.Events(ctx, ExportOptions{EventType: "customer_event"}))
	if events.Data[0].SDKEventName != "purchase" {
		t.Fatal("event mismatch")
	}
	event := Event{Name: "purchase", LinkID: link.ID, EventID: "sale-1", Properties: Fields{"amount": 12.5, "trial": false}}
	if must(api.Events.Publish(ctx, []Event{event, event})).Data.Accepted[1].Status != "duplicate" {
		t.Fatal("receipt mismatch")
	}
	for id, status := range map[string]int{"limited": 429, "redirect": 307, "broken": 200} {
		_, err := api.Links.Get(ctx, id)
		var failure *Error
		if !errors.As(err, &failure) || failure.Status != status || failure.RequestID != "req_1" {
			t.Fatalf("invalid error for %s: %v", id, err)
		}
		if status == 429 && (failure.RetryAfter != 7 || failure.Code != "rate_limited") {
			t.Fatal("missing retry metadata")
		}
	}
	cancelled, stop := context.WithCancel(ctx)
	stop()
	if _, err := api.Links.Get(cancelled, "slow"); !errors.Is(err, context.Canceled) {
		t.Fatal("lost cancellation")
	}
}
