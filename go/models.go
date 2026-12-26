package shortify

// Fields holds JSON metadata, a PATCH document, or an extensible analytics row.
type Fields map[string]any

type Response[T any] struct {
	Data       T
	RequestID  string
	Pagination *Pagination
}

type Pagination struct {
	Limit      int
	NextCursor *string
	HasMore    bool
}

type CreateLink struct {
	URL    string `json:"url"`
	Domain string `json:"domain"`
	Key    string `json:"key,omitempty"`
	LinkFields
}

type CreateDeepLink struct {
	AppID string `json:"appId"`
	Key   string `json:"key"`
	URL   string `json:"url,omitempty"`
	LinkFields
}

// LinkFields contains optional fields shared by both create requests.
type LinkFields struct {
	Title              string   `json:"title,omitempty"`
	Objects            Fields   `json:"objects,omitempty"`
	Tags               []string `json:"tags,omitempty"`
	Comments           string   `json:"comments,omitempty"`
	Password           string   `json:"password,omitempty"`
	ExpiresAt          string   `json:"expiresAt,omitempty"`
	ExpiredURL         string   `json:"expiredUrl,omitempty"`
	Tracking           Fields   `json:"tracking,omitempty"`
	DesktopOverrideURL string   `json:"desktopOverrideUrl,omitempty"`
	AndroidOverrideURL string   `json:"androidOverrideUrl,omitempty"`
	IOSOverrideURL     string   `json:"iosOverrideUrl,omitempty"`
	PlatformOverrides  Fields   `json:"platformOverrides,omitempty"`
	SocialPreview      Fields   `json:"socialPreview,omitempty"`
}

type Tag struct{ ID, Name, Color string }

type Link struct {
	ID, URL, Domain, Key, ShortLink, LinkType, Title       string
	DeepLinkAppID, Comments, ExpiresAt, ExpiredURL         *string
	DesktopOverrideURL, AndroidOverrideURL, IOSOverrideURL *string
	Objects, Tracking, SocialPreview                       Fields
	Tags                                                   []Tag
	Clicks, BotClicks                                      int64
	LastClicked, LastBotClickedAt                          *string
	CreatedAt, UpdatedAt                                   string
	PasswordProtected, Archived                            bool
}

type DeleteResult struct {
	ID                      string
	Deleted, AlreadyDeleted bool
}

type Domain struct {
	ID, Domain, CreatedAt, UpdatedAt                       string
	Verified, Primary, Archived                            bool
	RoutingProvider, DNSStatus, TLSStatus                  string
	CertificateExpiresAt, LastCheckedAt, ProvisioningError *string
	Placeholder, ExpiredURL, NotFoundURL                   *string
}

type Event struct {
	Name           string `json:"name"`
	LinkID         string `json:"linkId,omitempty"`
	ClickID        string `json:"clickId,omitempty"`
	AttributionID  string `json:"attributionId,omitempty"`
	SessionID      string `json:"sessionId,omitempty"`
	InstallID      string `json:"installId,omitempty"`
	EventID        string `json:"eventId,omitempty"`
	ExternalUserID string `json:"externalUserId,omitempty"`
	Properties     Fields `json:"properties,omitempty"`
}

type AcceptedEvent struct{ EventID, Status string }
type EventReceipt struct{ Accepted []AcceptedEvent }

type Summary struct {
	HumanClicks, BotClicks, UniqueVisitors, TotalClicks                                                   int64
	LastActivityAt                                                                                        *string
	LaunchViewImpressions, LaunchViewAutoOpenAttempts, LaunchViewPrimaryClicks, LaunchViewSecondaryClicks int64
}

type Report struct {
	Summary                                                                                          Summary
	Timeseries, CustomerEvents, TopLinks, RecentEvents                                               []Fields
	DeviceBreakdown, BrowserBreakdown, OSBreakdown                                                   []Fields
	GeoBreakdown, GeoCountryBreakdown, GeoCityBreakdown, GeoRegionBreakdown, GeoCountryCityBreakdown []Fields
	ReferrerBreakdown, CampaignBreakdown, DestinationBreakdown                                       []Fields
	LaunchViewMetrics                                                                                map[string]int64
}

type RawEvent struct {
	EventID, ProjectID, LinkID, Domain, LinkKey, LinkType, DeepLinkAppID                     string
	OccurredAt, EventType, ResponseKind, Country, Region, City, Platform                     string
	IsBot                                                                                    bool
	SDKEventName, SDKEventID, SessionID, ClickID, AttributionID, InstallID, ExternalUserHash string
	CustomerEventProperties                                                                  map[string]string
}
