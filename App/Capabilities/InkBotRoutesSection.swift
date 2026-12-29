import SwiftUI

/// Optional, profile-scoped deployment. No discovery credentials or addresses
/// are displayed, persisted, or transferred by this view.
@MainActor struct InkBotRoutesSection: View {
    let services: any AppServices
    let profile: String
    var writable: Bool = true

    private typealias Deployment = InkBotPluginDeployment
    private struct Status {
        let scope: InkBotDeploymentScope
        let install: Deployment.RoutesInstall?
        let release: InkBotReleaseFeed.RoutesRelease?
        let responding: Bool
    }

    @State private var status: Status?
    @State private var review: Deployment.RoutesReview?
    @State private var issue = ""
    @State private var busy = false
    @State private var generation = UUID()

    private var store: CapabilitiesStore? { (services as? SettingsServices)?.capabilities as? CapabilitiesStore }
    private var scope: InkBotDeploymentScope? {
        guard let store, let account = services.account, account.id == store.client.account.id,
              services.connection == .ready, !store.client.isShutDown,
              services.bots.contains(where: { !$0.hidden && $0.id == profile }) else { return nil }
        return InkBotDeploymentScope(accountID: account.id, profileID: profile, storeID: ObjectIdentifier(store))
    }
    private var canWrite: Bool {
        writable && scope != nil && store?.readOnlyGateway == false && (services as? AppModel)?.isReadOnlyGateway != true
            && !AddOnUpdate.shared.busy
    }

    var body: some View {
        Section {
            HStack {
                Label("Route discovery", systemImage: "network")
                Spacer()
                if busy { ProgressView() }
                else if let status, status.scope == scope {
                    Text(status.install.map { $0.plugin.enabled ? String(localized: "Enabled") : String(localized: "Not enabled") }
                         ?? String(localized: "Not installed")).foregroundStyle(Color.inkBotLabel2)
                }
            }
            if let status, status.scope == scope {
                details(status)
            } else if scope == nil {
                Text("Reconnect and choose an agent.")
            }
            if !issue.isEmpty { Text(verbatim: issue).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2) }
            if !issue.isEmpty || status?.release == nil || status?.install?.managed == false {
                if !issue.isEmpty || status?.install?.managed == false {
                    Text("On the host, back up any existing copy and follow the release instructions for InkBot/inkbot-routes in the Webapp profile.")
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
                Link("View the official release", destination: InkBotReleaseFeed.releaseURL)
            }
            Button("Check again") { Task { await refresh(force: true) } }
                .disabled(busy || scope == nil)
        } header: {
            Text(verbatim: Deployment.routesID)
        } footer: {
            Text("Use the profile that runs Hermes Webapp. Installation does not grant permission to open a LAN port.")
        }
        .task(id: scope) {
            generation = UUID()
            status = nil
            review = nil
            issue = ""
            busy = false
            await refresh(force: false)
        }
        .onDisappear { generation = UUID(); review = nil }
        .alert(item: $review) { plan in
            let label = Text(verb(plan.change, updating: plan.previous != nil))
            let submit: () -> Void = { Task { await apply(plan) } }
            return Alert(title: label, message: Text(verbatim: plan.summary),
                         primaryButton: plan.replacesFiles ? .destructive(label, action: submit) : .default(label, action: submit),
                         secondaryButton: .cancel())
        }
    }

    @ViewBuilder private func details(_ current: Status) -> some View {
        if let installed = current.install {
            LabeledContent("Installed", value: installed.plugin.version)
            if installed.plugin.enabled {
                Text(current.responding ? String(localized: "Gateway discovery is responding.") : String(localized: "Gateway discovery did not respond. Check the Webapp profile and reload the plugin on the host."))
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            }
            if !installed.managed {
                Text("The pinned source could not be verified. Back up and manage this plugin on the host.")
            }
        }
        if let release = current.release {
            LabeledContent("Latest release", value: release.version)
            if current.install == nil || (current.install?.managed == true && current.install?.older(than: release) == true) {
                action(.install(release), current)
            }
        } else {
            Text("No verified release for this plugin. Check again later.")
        }
        if let installed = current.install {
            if installed.managed && !installed.plugin.enabled { action(.enable, current) }
            if installed.lanTLS == true {
                Text("LAN permission saved. Reload the plugin on the host and reconnect to check the route. The gateway environment can override this setting.")
            } else if installed.plugin.enabled, installed.managed, installed.lanTLS == false {
                action(.allowLAN, current)
            }
            if installed.lanTLS == nil || !installed.managed || !issue.isEmpty || installed.lanTLS == true || !writable {
                Text("To change LAN access on the host, run hermes plugins config inkbot-routes in the Webapp profile, set lan_tls, then reload the plugin.")
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).textSelection(.enabled)
            }
        }
    }

    private func verb(_ change: Deployment.RoutesChange, updating: Bool) -> String {
        switch change {
        case .install: updating ? String(localized: "Update") : String(localized: "Install & enable")
        case .enable: String(localized: "Enable")
        case .allowLAN: String(localized: "Allow encrypted LAN access")
        }
    }

    private func action(_ change: Deployment.RoutesChange, _ current: Status) -> some View {
        Button(verb(change, updating: current.install != nil)) {
            Task { await prepare(change, current) }
        }.disabled(busy || !canWrite)
    }

    private func refresh(force: Bool) async {
        guard !busy, let scope, let store else { return }
        let token = generation
        busy = true
        issue = ""
        defer { if generation == token { busy = false } }
        await read(store, scope: scope, token: token, force: force)
    }

    private func read(_ store: CapabilitiesStore, scope expected: InkBotDeploymentScope, token: UUID, force: Bool) async {
        do {
            let deployment = Deployment(client: store.client, profile: profile, store: store)
            let install = try await deployment.routesInstall()
            var responding = false
            if install?.plugin.enabled == true { responding = (try? await store.client.routesPluginResponds()) == true }
            let release = await deployment.releaseFeed(force)?.routesRelease
            guard generation == token, scope == expected, !Task.isCancelled else { return }
            status = Status(scope: expected, install: install, release: release, responding: responding)
        } catch {
            guard generation == token, scope == expected, !Task.isCancelled else { return }
            status = nil
            issue = PageStates.scrubbed(CapabilitiesStore.detail(error))
        }
    }

    private func prepare(_ change: Deployment.RoutesChange, _ current: Status) async {
        guard !busy, canWrite, scope == current.scope, let store else { return }
        let token = generation
        busy = true
        issue = ""
        defer { if token == generation { busy = false } }
        do {
            let deployment = Deployment(client: store.client, profile: profile, store: store)
            let plan = try await deployment.reviewRoutes(change, previous: current.install)
            guard token == generation, scope == current.scope, canWrite else { return }
            review = plan
        } catch {
            if token == generation { issue = PageStates.scrubbed(CapabilitiesStore.detail(error)) }
        }
    }

    private func apply(_ plan: Deployment.RoutesReview) async {
        guard !busy, canWrite, let scope, scope == status?.scope, let store,
              profile == plan.profile, plan.clientID == ObjectIdentifier(store.client) else { return }
        guard !PluginInstallState.running else {
            issue = String(localized: "A plugin is already installing; please wait.")
            return
        }
        PluginInstallState.running = true
        let token = generation
        busy = true
        issue = ""
        defer {
            PluginInstallState.running = false
            if generation == token { busy = false }
        }
        do {
            let deployment = Deployment(client: store.client, profile: profile, store: store)
            if let next = try await deployment.applyRoutes(plan, stillCurrent: {
                token == generation && self.scope == scope && canWrite
            }) {
                if token == generation && self.scope == scope { review = next }
                return
            }
        } catch {
            guard token == generation, self.scope == scope else { return }
            issue = PageStates.scrubbed(CapabilitiesStore.detail(error))
        }
        guard token == generation, self.scope == scope else { return }
        await read(store, scope: scope, token: token, force: false)
    }
}
