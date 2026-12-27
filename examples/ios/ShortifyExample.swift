import Shortify
import SwiftUI

@main
struct ShortifyExample: App {
    @StateObject private var opens = TestOpens()
    // Configure these together with the Associated Domains entitlement.
    private let host = "go.example.com"
    fileprivate static let appKey = "pk_app_live_replace_me"
    fileprivate static let analyticsAppId = ""

    var body: some Scene {
        WindowGroup {
            LinkScreen(
                host: host,
                client: Self.appKey.hasSuffix("_replace_me") ? nil : try? DeepLinks(appKey: Self.appKey),
                opens: opens
            )
        }
    }
}

@MainActor
private final class TestOpens: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var delivery = "Waiting for permission"
    @Published private(set) var accepted = "—"
    @Published private(set) var clearFailed = false
    private var sdk: Shortify?
    private let preference = "opens-test-" + ShortifyExample.analyticsAppId
    private var observation: Task<Void, Never>?

    init() {
        let id = ShortifyExample.analyticsAppId
        let key = ShortifyExample.appKey
        guard !id.isEmpty, !key.hasSuffix("_replace_me") else { return }
        let consent: Consent
        switch UserDefaults.standard.string(forKey: preference) {
        case "granted": consent = .granted
        case "denied": consent = .denied
        default: consent = .unknown
        }
        enabled = consent == .granted
        do {
            let client = try Shortify.initialize(
                appId: id, appKey: key, config: .init(environment: "test"),
                analytics: .init(autoTrackOpens: true, consent: consent, initialRun: .unknown)
            )
            sdk = client
            observation = Task { [weak self] in
                for await status in await client.statuses() {
                    guard let self else { return }
                    self.delivery = status.state.rawValue
                    self.accepted = status.lastAcceptedSequence.map(String.init) ?? "—"
                    self.clearFailed = status.state == .clearFailed
                }
            }
        } catch { delivery = "Check your app configuration" }
    }

    func allowOrRetry() {
        guard let sdk, !clearFailed else { return }
        if enabled { Task { await sdk.retry() }; return }
        enabled = true
        UserDefaults.standard.set("granted", forKey: preference)
        Task { await sdk.setConsent(.granted) }
    }

    func clear() {
        guard let sdk else { return }
        enabled = false
        UserDefaults.standard.set("denied", forKey: preference)
        Task { await sdk.setConsent(.denied) }
    }

    deinit { observation?.cancel() }
}

private struct Request: Equatable {
    let url: URL
    let id = UUID()
}

private enum ScreenState {
    case idle, loading, unavailable, product(String)
}

private struct LinkScreen: View {
    let host: String
    let client: DeepLinks?
    @ObservedObject var opens: TestOpens
    @State private var request: Request?
    @State private var state: ScreenState = .idle

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Label(client == nil ? "Offline example" : "Universal Links", systemImage: "link")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.indigo)
                    Text("Open a product").font(.largeTitle.bold())
                    Text(client == nil
                         ? "Preview how your app uses a product code from a link. This example stays on your device."
                         : "Open a verified link or try the tea link below.")
                        .foregroundStyle(.secondary)
                    Text("https://\(host)/tea")
                        .font(.body.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    Button {
                        if client == nil {
                            route(["screen": .string("product"), "sku": .string("tea")])
                        } else if let url = URL(string: "https://\(host)/tea") {
                            request = Request(url: url)
                        }
                    } label: {
                        Text(client == nil ? "Preview product" : "Resolve link")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("resolve")
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(.indigo)
                    ResultView(state: state)
                    if client != nil && !ShortifyExample.analyticsAppId.isEmpty {
                        Text("Delivery · \(opens.delivery)")
                        Text("Last accepted sequence · \(opens.accepted)")
                        Button(opens.enabled ? "Retry delivery" : "Share a random ID and app opens in Test") {
                            opens.allowOrRetry()
                        }.disabled(opens.clearFailed)
                        Button("Stop and clear saved opens") { opens.clear() }
                        if opens.clearFailed { Text("Could not clear saved opens") }
                    }
                }
                .padding(24)
            }
            .navigationTitle("Shortify")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onOpenURL { request = Request(url: $0) }
        .task(id: request) {
            guard let request, let client else { return }
            state = .loading
            do {
                let link = try await client.handle(request.url, host: host)
                guard !Task.isCancelled else { return }
                route(link?.objects)
            } catch {
                if !Task.isCancelled { state = .unavailable }
            }
        }
    }

    private func route(_ objects: [String: JSONValue]?) {
        // Only a known screen and product may be opened. Apply your own access checks here.
        guard objects?["screen"] == .string("product"), objects?["sku"] == .string("tea") else {
            state = .unavailable
            return
        }
        state = .product("Green tea")
    }
}

private struct ResultView: View {
    let state: ScreenState

    @ViewBuilder var body: some View {
        switch state {
        case .idle: EmptyView()
        case .loading: ProgressView("Resolving link…")
        case .unavailable: Label("This product is unavailable.", systemImage: "exclamationmark.circle")
        case .product(let title):
            HStack(spacing: 18) {
                Image(systemName: "leaf.fill").font(.largeTitle).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.title2.bold())
                    Text("Product code · tea").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(22)
            .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 18))
            .accessibilityElement(children: .combine)
        }
    }
}

#Preview("Offline") { LinkScreen(host: "go.example.com", client: nil, opens: TestOpens()) }
#Preview("Product") { ResultView(state: .product("Green tea")).padding() }
