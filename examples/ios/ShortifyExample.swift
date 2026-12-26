import Shortify
import SwiftUI

@main
struct ShortifyExample: App {
    // Configure these together with the Associated Domains entitlement.
    private let host = "go.example.com"
    private let appKey = "pk_app_live_replace_me"

    var body: some Scene {
        WindowGroup {
            LinkScreen(
                host: host,
                client: appKey.hasSuffix("_replace_me") ? nil : try? DeepLinks(appKey: appKey)
            )
        }
    }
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

#Preview("Offline") { LinkScreen(host: "go.example.com", client: nil) }
#Preview("Product") { ResultView(state: .product("Green tea")).padding() }
