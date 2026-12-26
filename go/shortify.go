// Package shortify provides a context-aware server client for the Shortify v1 API.
package shortify

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var (
	serverKey           = regexp.MustCompile(`^sk_(live|web)_[!-~]+$`)
	validID             = regexp.MustCompile(`^[a-zA-Z0-9_-]+$`)
	validIdempotencyKey = regexp.MustCompile(`^[!-~]{1,255}$`)
)

// Error is a structured HTTP, transport or response decoding failure.
// RetryAfter is the server's delay in seconds, or zero when absent.
type Error struct {
	Status                   int
	Code, Message, RequestID string
	RetryAfter               int
	Details                  any
	cause                    error
}

func (e *Error) Error() string { return fmt.Sprintf("%s (%s)", e.Message, e.Code) }
func (e *Error) Unwrap() error { return e.cause }

type Config struct {
	BaseURL string
	Timeout time.Duration
}

type transport struct {
	key    string
	base   string
	client *http.Client
}

type Client struct {
	Links     Links[CreateLink]
	DeepLinks Links[CreateDeepLink]
	Domains   Domains
	Analytics Analytics
	Events    Events
}

func New(key string) (*Client, error) { return NewWithConfig(key, Config{}) }

// NewWithConfig defaults to https://api.shortify.com and a ten-second timeout.
func NewWithConfig(key string, config Config) (*Client, error) {
	if !serverKey.MatchString(key) {
		return nil, errors.New("expected a Shortify Server API Key")
	}
	if config.Timeout == 0 {
		config.Timeout = 10 * time.Second
	}
	if config.Timeout < 0 {
		return nil, errors.New("invalid timeout")
	}
	if config.BaseURL == "" {
		config.BaseURL = "https://api.shortify.com"
	}
	u, err := url.Parse(config.BaseURL)
	if err != nil || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || (u.Path != "" && u.Path != "/") {
		return nil, errors.New("expected an API origin without a path or credentials")
	}
	local := u.Hostname() == "localhost" || u.Hostname() == "::1" || u.Hostname() == "127.0.0.1"
	if u.Scheme != "https" && !(local && u.Scheme == "http") {
		return nil, errors.New("use HTTPS outside loopback")
	}
	t := &transport{key: key, base: u.Scheme + "://" + u.Host + "/v1/", client: &http.Client{
		Timeout:       config.Timeout,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
	return &Client{
		Links: Links[CreateLink]{t, "links"}, DeepLinks: Links[CreateDeepLink]{t, "deep-links"},
		Domains: Domains{t}, Analytics: Analytics{t}, Events: Events{t},
	}, nil
}

func send[T any](ctx context.Context, t *transport, method, path string, body any, idempotencyKey string) (*Response[T], error) {
	var payload io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		payload = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, t.base+path, payload)
	if err != nil {
		return nil, err
	}
	req.Header.Set("api-key", t.key)
	req.Header.Set("Accept", "application/json")
	req.Header.Set("X-Shortify-Sdk-Name", "shortify-go")
	req.Header.Set("X-Shortify-Sdk-Version", "0.1.0")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if idempotencyKey != "" {
		if !validIdempotencyKey.MatchString(idempotencyKey) {
			return nil, errors.New("invalid idempotency key")
		}
		req.Header.Set("Idempotency-Key", idempotencyKey)
	}
	raw, err := t.client.Do(req)
	if err != nil {
		return nil, networkError(err)
	}
	defer raw.Body.Close()
	data, err := io.ReadAll(raw.Body)
	if err != nil {
		return nil, networkError(err)
	}
	var envelope struct {
		Success    *bool
		RequestID  string
		Data       json.RawMessage
		Pagination *Pagination
		Error      *struct {
			Code, Message string
			Details       any
		}
	}
	retry, _ := strconv.Atoi(raw.Header.Get("Retry-After"))
	failed := &Error{Status: raw.StatusCode, Code: "invalid_response", Message: "Invalid Shortify response",
		RequestID: raw.Header.Get("X-Request-Id"), RetryAfter: retry}
	if json.Unmarshal(data, &envelope) != nil || envelope.Success == nil {
		return nil, failed
	}
	if envelope.RequestID != "" {
		failed.RequestID = envelope.RequestID
	}
	if !*envelope.Success || raw.StatusCode < 200 || raw.StatusCode >= 300 {
		if problem := envelope.Error; problem != nil && problem.Code != "" {
			failed.Code, failed.Message, failed.Details = problem.Code, problem.Message, problem.Details
		}
		return nil, failed
	}
	page := envelope.Pagination
	if failed.RequestID == "" || bytes.Equal(envelope.Data, []byte("null")) ||
		(bytes.HasPrefix(envelope.Data, []byte("[")) && page == nil) ||
		(page != nil && page.HasMore && (page.NextCursor == nil || *page.NextCursor == "")) {
		return nil, failed
	}
	result := &Response[T]{RequestID: failed.RequestID, Pagination: page}
	decoder := json.NewDecoder(bytes.NewReader(envelope.Data))
	decoder.UseNumber()
	if decoder.Decode(&result.Data) != nil {
		return nil, failed
	}
	return result, nil
}

func networkError(err error) *Error {
	code := "transport_error"
	if errors.Is(err, context.Canceled) {
		code = "cancelled"
	}
	if errors.Is(err, context.DeadlineExceeded) {
		code = "timeout"
	}
	return &Error{Code: code, Message: "Shortify request failed", cause: err}
}

type ListOptions struct {
	Limit                             int
	Search, Cursor, Tag, Domain, Sort string
	Archived                          bool
}

func (o ListOptions) query() string {
	q := url.Values{"archived": {strconv.FormatBool(o.Archived)}}
	add(q, "search", o.Search, "cursor", o.Cursor, "tag", o.Tag, "domain", o.Domain, "sort", o.Sort)
	if o.Limit > 0 {
		q.Set("limit", strconv.Itoa(o.Limit))
	}
	return "?" + q.Encode()
}

func add(q url.Values, pairs ...string) {
	for i := 0; i < len(pairs); i += 2 {
		if pairs[i+1] != "" {
			q.Set(pairs[i], pairs[i+1])
		}
	}
}

type Links[C CreateLink | CreateDeepLink] struct {
	t    *transport
	path string
}

func (l Links[C]) List(ctx context.Context, query ListOptions) (*Response[[]Link], error) {
	return send[[]Link](ctx, l.t, "GET", l.path+query.query(), nil, "")
}

// Create accepts a stable idempotency key, or an empty string to omit the header.
func (l Links[C]) Create(ctx context.Context, input C, idempotencyKey string) (*Response[Link], error) {
	return send[Link](ctx, l.t, "POST", l.path, input, idempotencyKey)
}

func byID[T any](ctx context.Context, t *transport, method, path, id string, body any) (*Response[T], error) {
	if !validID.MatchString(id) {
		return nil, errors.New("invalid resource ID")
	}
	return send[T](ctx, t, method, path+"/"+id, body, "")
}

func (l Links[C]) Get(ctx context.Context, id string) (*Response[Link], error) {
	return byID[Link](ctx, l.t, "GET", l.path, id, nil)
}

// Update accepts v1 fields. Use nil to explicitly clear a nullable field.
func (l Links[C]) Update(ctx context.Context, id string, patch Fields) (*Response[Link], error) {
	if patch == nil {
		return nil, errors.New("provide an update document")
	}
	return byID[Link](ctx, l.t, "PATCH", l.path, id, patch)
}

// Delete permanently removes the link.
func (l Links[C]) Delete(ctx context.Context, id string) (*Response[DeleteResult], error) {
	return byID[DeleteResult](ctx, l.t, "DELETE", l.path, id, nil)
}

type Domains struct{ t *transport }

func (d Domains) Get(ctx context.Context, id string) (*Response[Domain], error) {
	return byID[Domain](ctx, d.t, "GET", "domains", id, nil)
}

func (d Domains) List(ctx context.Context, query ListOptions) (*Response[[]Domain], error) {
	query.Tag = ""
	return send[[]Domain](ctx, d.t, "GET", "domains"+query.query(), nil, "")
}

type Events struct{ t *transport }

func (e Events) Publish(ctx context.Context, events []Event) (*Response[EventReceipt], error) {
	if len(events) < 1 || len(events) > 50 {
		return nil, errors.New("send 1 to 50 events")
	}
	for _, ev := range events {
		if strings.TrimSpace(ev.LinkID+ev.ClickID+ev.AttributionID) == "" {
			return nil, errors.New("missing event link context")
		}
	}
	return send[EventReceipt](ctx, e.t, "POST", "events", Fields{"events": events}, "")
}

func (e Events) Track(ctx context.Context, event Event) (*Response[EventReceipt], error) {
	return e.Publish(ctx, []Event{event})
}

type Analytics struct{ t *transport }
type AnalyticsOptions struct{ Range, Traffic string }
type ExportOptions struct {
	Range, EventType, Cursor string
	Limit                    int
}

func (a Analytics) report(ctx context.Context, path, id string, query AnalyticsOptions) (*Response[Report], error) {
	if !validID.MatchString(id) {
		return nil, errors.New("invalid resource ID")
	}
	q := url.Values{}
	add(q, "range", query.Range, "traffic", query.Traffic)
	return send[Report](ctx, a.t, "GET", "analytics/"+path+"/"+id+"?"+q.Encode(), nil, "")
}

func (a Analytics) Link(ctx context.Context, id string, query AnalyticsOptions) (*Response[Report], error) {
	return a.report(ctx, "links", id, query)
}

func (a Analytics) App(ctx context.Context, id string, query AnalyticsOptions) (*Response[Report], error) {
	return a.report(ctx, "deep-link-apps", id, query)
}

func (a Analytics) Events(ctx context.Context, query ExportOptions) (*Response[[]RawEvent], error) {
	q := url.Values{}
	add(q, "range", query.Range, "eventType", query.EventType, "cursor", query.Cursor)
	if query.Limit > 0 {
		q.Set("limit", strconv.Itoa(query.Limit))
	}
	return send[[]RawEvent](ctx, a.t, "GET", "analytics/events?"+q.Encode(), nil, "")
}
