// Managed connectors share the directory filters with the gateway’s own connectors.
// The full managed catalog retains its category filters and account-level actions.

import SwiftUI
import UIKit

struct ManagedAppsSection: View {
    enum Scope { case connected, available, search }

    @Bindable var model: CapabilitiesModel
    let router: SettingsRouter
    var scope: Scope = .available
    var discovery: ConnectorDiscovery?

    static func isQuiet(_ model: CapabilitiesModel) -> Bool {
        guard let managed = model.managed, managed.phase == .unavailable else { return false }
        return NousAccountBox.isQuiet(managed.nous.state, unavailable: true, read: managed.nous.didRead)
    }

    var body: some View {
        if let managed = model.managed {
            switch managed.phase {
            case .ready:
                ready(managed)
            case .loading:
                if (scope == .available && !showingCatalogSkeleton) || (model.servers?.isEmpty == true && scope == .connected) {
                    Section { ForEach(0..<2, id: \.self) { _ in SkeletonLine() } }
                }
            case .failed:
                section(managed)
            case .signedOut, .tooOld, .unavailable:
                if scope == .available {
                    if Self.isQuiet(model) {
                        Section {} footer: { InkBotSectionFooter { nousBox(managed) } }
                    } else {
                        section(managed)
                    }
                }
            }
        }
    }

    private var showingCatalogSkeleton: Bool {
        model.catalog == nil && model.isConnected && model.catalogError == nil
    }

    private func nousBox(_ managed: ManagedAppsModel) -> some View {
        // [nous-sign-in] why the apps can't show, and Sign In to Nous when that is the reason
        let key = "\(managed.profile)|\(managed.phase == .unavailable)"
        return NousAccountBox(nous: managed.nous, botName: model.botName, unavailable: managed.phase == .unavailable, readOnly: model.readOnly)
            .task(id: key) {
                managed.nous.presenter = model.presenter
                // A read that turns the section quiet moves it to the footer slot: the moved box doesn't read again.
                guard managed.nous.readKey != key else { return }
                await managed.nous.refresh(profile: managed.profile)
                if !Task.isCancelled { managed.nous.readKey = key }
            }
    }

    @ViewBuilder private func section(_ managed: ManagedAppsModel) -> some View {
        Section {
            switch managed.phase {
            case .loading:
                ForEach(0..<2, id: \.self) { _ in SkeletonLine() }
            case .signedOut, .unavailable:
                nousBox(managed)
            case .tooOld:
                ManagedEmptyRow(title: String(localized: "Managed Apps Need a Newer Hermes"), detail: ConnectorFailure.tooOldWords, id: "managed.too-old")
            case .failed(let reason):
                VStack(alignment: .leading, spacing: dp(8)) {
                    Text("Couldn’t reach the managed apps.").font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                    Text("\(reason) Your other connectors are unaffected; nothing was turned off.").font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { managed.load(force: true) }.inkBotBorderedButtonStyle().padding(.top, dp(2))
                        .accessibilityIdentifier("managed.retry")
                }
                .padding(.vertical, dp(6))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("managed.failed")
            case .ready:
                EmptyView()
            }
        } header: { InkBotSectionLabel { Text("Managed Apps") } }
    }

    @ViewBuilder private func ready(_ managed: ManagedAppsModel) -> some View {
        if let error = managed.refreshError {
            LoadErrorSection(title: String(localized: "Couldn’t reach the managed apps."), reason: error) { managed.load(force: true) }
        }
        if scope != .connected, let failure = managed.catalogFailure {
            LoadErrorSection(title: String(localized: "Couldn’t Load Apps"),
                             reason: failure.words(fallback: String(localized: "The app catalog is unavailable right now. Try again later."))) {
                managed.load(force: true)
            }
        }
        // The Connected tab groups both sources by state in ConnectorsSections.
        if scope != .connected { directory(managed) }
    }

    @ViewBuilder private func directory(_ managed: ManagedAppsModel) -> some View {
        let query = scope == .search ? model.query.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let shown = scope == .search ? managed.apps.filter { $0.matches(query) }
            : discovery?.managedRows ?? managed.apps.filter { !$0.isMine }
        if !shown.isEmpty {
            let stale = managed.fromCache || managed.refreshError != nil
            Section {
                ForEach(shown) { app in
                    ManagedDirectoryRow(model: model, managed: managed, router: router, app: app)
                }
            } header: {
                HStack(spacing: dp(8)) {
                    Text("Connect via Nous")
                        .font(Font.inkBot(.title3, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if !stale && scope == .available {
                        Button {
                            router.push(ManagedCatalogController(model: model, router: router))
                        } label: {
                            HStack(spacing: dp(4)) {
                                Text("All \(managed.apps.count)")
                                Image(systemName: "chevron.forward").font(Font.inkBot(.caption, weight: .semibold))
                            }
                            .font(Font.inkBot(.subheadline, weight: .medium))
                            .foregroundStyle(Color.inkBotTintText)
                            .frame(minHeight: dp(44))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(InkBotPressStyle.tile)
                        .accessibilityLabel("See all \(managed.apps.count) apps")
                        .accessibilityIdentifier("managed.browse")
                    }
                }
                .textCase(nil)
                .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(4), trailing: dp(4)))
            } footer: { InkBotSectionFooter {
                Text("Agents using the same Nous account share these connections.")
            } }
        } else if scope == .available, managed.catalogLoading, !showingCatalogSkeleton {
            Section { SkeletonLine() } header: { InkBotSectionLabel { Text("Managed Apps") } }
        }
    }
}

/// Discovery, search and the full directory all use the same sign-in checks.
struct ManagedDirectoryRow: View {
    let model: CapabilitiesModel
    let managed: ManagedAppsModel
    let router: SettingsRouter
    let app: ManagedApp

    var body: some View {
        let stale = managed.fromCache || managed.refreshError != nil
        let busy = managed.busy.contains(app.slug)
        let waiting = managed.waiting(app.slug)
        if app.verb == .connect, !stale, !waiting {
            AvailableAppRow(title: app.name, purpose: app.directoryPurpose, rowID: "managed-row-\(app.slug)",
                            connectID: "managed-connect-\(app.slug)", readOnly: managed.readOnly || model.readOnly,
                            busy: busy, canConnect: model.isConnected && model.isMarketAccount && managed.catalogFailure == nil,
                            open: { connect in
                guard model.isMarketAccount, managed.profile == model.profile, let current = managed.app(app.slug) else { return }
                if connect, current.verb == .connect, model.isConnected, !model.readOnly, !managed.readOnly,
                   managed.catalogFailure == nil, !managed.waiting(app.slug) {
                    managed.connect(app.slug)
                }
                openDetails()
            }) {
                ManagedLogo(app: app, size: SkillRowMetrics.icon)
            }
            .connectedRowInsets()
        } else {
            ManagedAppRow(app: app, busy: busy, connecting: waiting, showDescription: true, fromCache: stale, open: openDetails)
        }
    }

    private func openDetails() {
        router.push(ManagedAppController(model: model, slug: app.slug, router: router))
    }
}

struct ManagedEmptyRow: View {
    let title: String
    let detail: String
    let id: String

    var body: some View {
        // [design-study step 2] The one empty state (`InkBotEmptyStateView`), as a row in the list.
        InkBotEmptyStateView(symbol: "puzzlepiece.extension", title: title, text: detail, placement: .inline)
        .padding(.vertical, dp(12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// An account-level connector opens its own access controls. Unlike the
/// gateway switch, these controls apply to everyone using this Nous account.
struct ManagedAppRow: View {
    let app: ManagedApp
    var busy = false
    var connecting = false
    var showDescription = false
    var fromCache = false
    let open: () -> Void

    private var subtitle: String {
        if fromCache { return String(localized: "Last saved · Not verified") }
        if connecting { return String(localized: "Connecting") }
        if app.needsAttention || app.orgLocked || app.state == .connecting || app.state == .unknown { return app.stateWord }
        if DeviceWord.isMac, showDescription, !app.directoryPurpose.isEmpty { return app.directoryPurpose }
        return app.stateWord
    }

    var body: some View {
        HStack(spacing: SkillRowMetrics.gap) {
            Button(action: open) {
                ConnectedAppLabel(title: app.name, subtitle: subtitle,
                                  tone: fromCache ? .quiet : ConnectorTone.of(app, connecting: connecting)) {
                    ManagedLogo(app: app, size: SkillRowMetrics.icon)
                }
            }
            .buttonStyle(InkBotPressStyle.card)
            .accessibilityElement(children: .combine)
            .accessibilityValue(fromCache || subtitle == app.stateWord ? "" : app.stateWord)
            .accessibilityIdentifier("managed-row-\(app.slug)")
            if busy {
                ProgressView().accessibilityLabel("Connecting \(app.name)")
            }
        }
        .connectedRowInsets()
    }
}

/// Managed and installed copies of an app use the same artwork, even on first display offline.
struct ManagedLogo: View {
    let app: ManagedApp
    var size: CGFloat = 34

    var body: some View {
        CatalogLogo(name: app.name, slugs: [app.slug, app.slug.replacingOccurrences(of: "_", with: "")],
                    size: size, managedLogo: app.logoURL)
    }
}

@MainActor final class ManagedLogoStore {
    static let shared = ManagedLogoStore()
    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    func image(_ link: String?) async -> UIImage? {
        guard let link, let url = ManagedSignInBrowser.accepts(link) else { return nil }
        if let hit = cache.object(forKey: link as NSString) { return hit }
        guard let (data, response) = try? await session.data(from: url), let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count <= 256 * 1024, let image = await SVGLogo.decode(data) else { return nil }
        cache.setObject(image, forKey: link as NSString)
        return image
    }
}
