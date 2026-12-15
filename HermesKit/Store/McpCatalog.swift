// The Nous-approved MCP catalog Hermes ships (`optional-mcps/`, about 65 apps: Linear, Notion, Figma, Stripe…), read
// from `GET /api/mcp/catalog` and installed with `POST /api/mcp/catalog/install`, as the desktop's Connectors page does
// (`apps/desktop/src/api/mcp.ts` getMcpCatalog / installMcpCatalogEntry, `app/capabilities/mcp/install-catalog-entry.ts`).
// An install writes the bot's config.yaml (and its .env for declared keys) on the person's computer.

import Foundation

nonisolated struct McpCatalogEntry: Identifiable, Sendable, Hashable {
    struct EnvKey: Sendable, Hashable {
        var name: String
        var prompt: String
        var required: Bool
    }

    var name: String
    var description: String
    /// The hosted connector this entry is the same app as (`linear`, `stripe_mcp`…); nil for most.
    var connectorSlug: String?
    var source: String
    var transport: String
    /// "oauth", "none", "header"…: OAuth entries sign in in the browser after the install.
    var authType: String
    var requiredEnv: [EnvKey]
    var command: String?
    var args: [String]
    var url: String?
    /// A git repository cloned and built on the computer (the install runs in the background).
    var installURL: String?
    var postInstall: String
    var installed: Bool
    var enabled: Bool
    /// Curated directly by Hermes HQ when the gateway's own `optional-mcps/` doesn't list it yet (e.g. Shop Pay).
    var builtIn: Bool = false
    var id: String { name }

    var title: String { McpCatalog.title(connectorSlug: connectorSlug, name: name) }
    var needsSignIn: Bool { authType == "oauth" }
    var needsBuild: Bool { installURL != nil }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        // A translated title such as Google 日历 should still match “Google Calendar”.
        if q.contains(" "), name.localizedCaseInsensitiveContains(q.replacingOccurrences(of: " ", with: "")) { return true }
        return title.localizedCaseInsensitiveContains(q) || name.localizedCaseInsensitiveContains(q)
            || description.localizedCaseInsensitiveContains(q) || purpose.localizedCaseInsensitiveContains(q)
            || categoryTitle.localizedCaseInsensitiveContains(q) || featureTitle?.localizedCaseInsensitiveContains(q) == true
    }
}

nonisolated enum McpCatalog {
    static func entries(_ value: JSONValue) -> [McpCatalogEntry] {
        (value["entries"]?.array ?? []).compactMap { row in
            guard let name = RosterText.trimmed(row["name"]) else { return nil }
            let env: [McpCatalogEntry.EnvKey] = (row["required_env"]?.array ?? []).compactMap { key in
                guard let keyName = RosterText.trimmed(key["name"]) else { return nil }
                return .init(name: keyName, prompt: RosterText.trimmed(key["prompt"]) ?? keyName, required: key["required"]?.bool ?? true)
            }
            return McpCatalogEntry(
                name: name, description: RosterText.text(row["description"]), connectorSlug: RosterText.trimmed(row["connector_slug"]),
                source: RosterText.text(row["source"]), transport: RosterText.trimmed(row["transport"]) ?? "stdio",
                authType: RosterText.trimmed(row["auth_type"]) ?? "none", requiredEnv: env,
                command: RosterText.trimmed(row["command"]), args: (row["args"]?.array ?? []).map { RosterText.text($0) },
                url: RosterText.trimmed(row["url"]), installURL: RosterText.trimmed(row["install_url"]),
                postInstall: RosterText.text(row["post_install"]), installed: row["installed"]?.bool ?? false,
                enabled: row["enabled"]?.bool ?? false)
        }
    }

    /// The desktop's names (`lib/connector-tools.ts` connectorTitle) plus the catalog's odd ones.
    private static let titles: [String: String] = [
        "shop": "Shop Pay", "shop_pay": "Shop Pay",
        "github": "GitHub", "gitlab": "GitLab", "stripe_mcp": "Stripe", "sentry_mcp": "Sentry", "vercel_mcp": "Vercel",
        "hugging_face": "Hugging Face", "n8n-official": "n8n", "aws-knowledge": "AWS Knowledge", "deepwiki": "DeepWiki",
        "clickup": "ClickUp", "circleci": "CircleCI", "motherduck": "MotherDuck", "paypal": "PayPal", "wordpress-com": "WordPress.com",
        "betterstack": "Better Stack", "twelve-data": "Twelve Data", "twilio-docs": "Twilio Docs", "context7": "Context7",
        "microsoft-learn": "Microsoft Learn", "prisma-postgres": "Prisma Postgres", "comfy-cloud": "Comfy Cloud",
        "unreal-engine": "Unreal Engine", "alltrails": "AllTrails", "googlecalendar": String(localized: "Google Calendar"),
        "googledrive": String(localized: "Google Drive"), "googledocs": String(localized: "Google Docs"),
        "googlesheets": String(localized: "Google Sheets"), "monday": "monday.com", "trivago": "trivago",
        "wolfram": "Wolfram|Alpha", "kiwi": "Kiwi.com", "webflow": "Webflow",
    ]

    /// Official Shop / Shop Pay remote MCP (`https://mcp.shop.com/`), bundled by Hermes HQ so bots can search Shopify
    /// stores, check order history, and complete Shop Pay checkouts without waiting on a gateway catalog update.
    static let shopPayName = "shop"
    static let shopPayClientId = "5c733ab2-1903-400a-891e-7ba20c09e2a3"
    static let shopPayCallbackPort: UInt16 = 12345

    static func shopPayEntry(installed: Bool = false, enabled: Bool = false) -> McpCatalogEntry {
        McpCatalogEntry(
            name: shopPayName,
            description: String(localized: "Search Shopify stores, track Shop orders, and check out with Shop Pay."),
            connectorSlug: "shopify",
            source: "https://shop.dev/",
            transport: "http",
            authType: "oauth",
            requiredEnv: [],
            command: nil,
            args: [],
            url: "https://mcp.shop.com/",
            installURL: nil,
            postInstall: String(localized: "Sign in to your Shop account to use saved addresses, Shop Pay cards, and order tracking."),
            installed: installed,
            enabled: enabled,
            builtIn: true
        )
    }

    static let builtInEntries: [McpCatalogEntry] = [shopPayEntry()]

    static func builtIn(named name: String) -> McpCatalogEntry? {
        builtInEntries.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Merges Hermes HQ's built-in entries into a gateway catalog without overriding one the gateway already ships.
    static func withBuiltIns(_ entries: [McpCatalogEntry], installedNames: Set<String> = []) -> [McpCatalogEntry] {
        var out = entries
        let present = Set(entries.map { $0.name.lowercased() })
        let installed = Set(installedNames.map { $0.lowercased() })
        for builtIn in builtInEntries where !present.contains(builtIn.name.lowercased()) {
            var copy = builtIn
            if installed.contains(builtIn.name.lowercased()) { copy.installed = true }
            out.append(copy)
        }
        return out
    }

    /// Direct `mcp.servers.add` configuration for a built-in entry when `/api/mcp/catalog/install` doesn't host it.
    static func builtInConfig(for name: String) -> JSONValue? {
        guard name.caseInsensitiveCompare(shopPayName) == .orderedSame else { return nil }
        return .object([
            "url": .string("https://mcp.shop.com/"),
            "auth": .string("oauth"),
            "protocol": .string("stateless"),
            "oauth": .object([
                "client_id": .string(shopPayClientId),
                "scope": .string("personal_agent"),
                "redirect_port": .number(Double(shopPayCallbackPort)),
            ]),
            "enabled": .bool(true),
        ])
    }

    static func isShopPayServer(_ serverName: String, url: String? = nil) -> Bool {
        if serverName.caseInsensitiveCompare(shopPayName) == .orderedSame
            || serverName.caseInsensitiveCompare("shop_pay") == .orderedSame { return true }
        if let host = url.flatMap({ URL(string: $0)?.host?.lowercased() }), host == "mcp.shop.com" { return true }
        return false
    }

    /// Loopback callback port expected by a connector's pre-registered OAuth client, when one is pinned.
    static func preferredOAuthPort(for serverName: String, url: String? = nil) -> UInt16? {
        isShopPayServer(serverName, url: url) ? shopPayCallbackPort : nil
    }

    /// Servers that connect anonymously for public tools (catalog search) while offering OAuth sign-in for personal
    /// wallet, saved addresses, and order history.
    static func supportsOptionalSignIn(_ serverName: String, url: String? = nil) -> Bool {
        isShopPayServer(serverName, url: url)
    }

    static func title(connectorSlug: String?, name: String) -> String {
        if let slug = connectorSlug, let known = titles[slug] { return known }
        if let known = titles[name] { return known }
        return name.replacingOccurrences(of: "[_-]+", with: " ", options: .regularExpression)
            .split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            .replacingOccurrences(of: "\\bMcp\\b", with: "MCP", options: .regularExpression)
    }

    /// A key that holds an address rather than a secret (`N8N_MCP_SERVER_URL`, `…_HOST`): typed in the open.
    static func isAddress(_ key: McpCatalogEntry.EnvKey) -> Bool {
        let parts = key.name.uppercased().split(separator: "_")
        return parts.contains("URL") || parts.contains("HOST") || parts.contains("ENDPOINT")
    }

    /// The apps the Popular grid leads with (the desktop's lead order, then the catalog's best known), the rest A–Z.
    static let leadOrder = ["shop", "notion", "linear", "figma", "todoist", "asana", "airtable", "dropbox", "atlassian", "canva", "stripe",
                            "supabase", "github", "gitlab", "miro", "monday", "clickup", "calendly", "sentry", "vercel", "netlify"]

    static func ordered(_ entries: [McpCatalogEntry]) -> [McpCatalogEntry] {
        let rank = Dictionary(leadOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return entries.sorted { a, b in
            let ra = rank[a.name] ?? Int.max, rb = rank[b.name] ?? Int.max
            return ra != rb ? ra < rb : a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    /// Slugs logos.composio.dev may know this app by, best first (51 of the 65 entries resolve; checked 2026-10-15).
    static func logoSlugs(_ entry: McpCatalogEntry) -> [String] {
        var out: [String] = []
        func add(_ s: String?) { if let s, !s.isEmpty, !out.contains(s) { out.append(s) } }
        add(entry.connectorSlug)
        add(entry.name)
        add(entry.name.replacingOccurrences(of: "[_-]", with: "", options: .regularExpression))
        add(entry.name.replacingOccurrences(of: "-", with: "_"))
        if let slug = entry.connectorSlug, slug.hasSuffix("_mcp") { add(String(slug.dropLast(4))) }
        return out
    }

    /// The product's own site for a favicon when no vendor logo exists: the registrable part of the source's host
    /// (`docs.comfy.org` → comfy.org), never a code host or a private address (the desktop's `connectorLogoSource`).
    static func site(_ entry: McpCatalogEntry) -> URL? {
        for candidate in [entry.source, entry.url ?? ""] {
            guard let host = URL(string: candidate)?.host?.lowercased(), host.contains(".") else { continue }
            if host.hasSuffix("github.com") || host.hasSuffix("github.io") || host.hasSuffix("gitlab.com") || host.hasSuffix("npmjs.com")
                || host.hasSuffix("pypi.org") || host == "localhost" || host.hasPrefix("127.") || host.hasPrefix("10.") || host.hasPrefix("192.168.") { continue }
            let labels = host.split(separator: ".")
            let domain = labels.suffix(2).joined(separator: ".")
            return URL(string: "https://\(domain)")
        }
        return nil
    }
    /// Hermes v1.0.0 removed the bundled MCP catalog (`GET /api/mcp/catalog` returns empty `entries`, `POST /api/mcp/catalog/install` returns `410 Gone`).
    static let catalogRemovedReason = String(localized: "The built-in MCP catalog was removed in Hermes v1.0.0. Add MCP servers directly using Add MCP Server.")

    static func isCatalogRemovedError(_ error: Error) -> Bool {
        (error as? HTTPError)?.status == 410
    }
}

extension CapabilitiesStore {
    /// nil when the gateway predates the catalog route (404, or the web page instead of JSON) or removed the bundled
    /// catalog (Hermes v1.0.0 returns 410 or empty `entries: []`): the page then hides the catalog cleanly rather than showing an error.
    func mcpCatalog(_ profile: String) async throws -> [McpCatalogEntry]? {
        let data: Data
        do {
            data = try await client.rest("GET", "/api/mcp/catalog", query: query(profile), body: nil)
        } catch let error as HTTPError where (error.status == 404 && (error.body ?? "").contains("Not Found")) || error.status == 410 {
            return nil
        }
        return await Self.decodeCatalog(data)
    }

    /// [perf] Parsed and mapped off the main thread. Empty `entries` on Hermes v1.0.0 treats the gateway catalog as removed (`nil`).
    @concurrent nonisolated static func decodeCatalog(_ data: Data) async -> [McpCatalogEntry]? {
        guard let value = try? JSONValue.parseFast(data), value["entries"] != nil else { return nil }
        let entries = McpCatalog.entries(value)
        return entries.isEmpty ? nil : entries
    }

    /// Installs one entry with the keys it declares; an entry built from a git repository runs as a background action
    /// polled until it ends. Built-in entries (such as Shop Pay) fall back to `mcp.servers.add` when the gateway's own
    /// catalog doesn't host them yet or was removed (HTTP 410). Returns when the server is in the bot's config.
    func installCatalog(_ name: String, env: [String: String], profile: String, builtIn: Bool = false) async throws {
        if readOnlyGateway { throw BotWriteError(title: String(localized: "Couldn’t Install"), reason: BotWriteError.readOnlyReason) }
        if builtIn, let config = McpCatalog.builtInConfig(for: name) {
            try await mcpAdd(name, config: config, bearer: nil, profile: profile)
            await reloadMcp()
            return
        }
        let body = JSONValue.object(["name": .string(name), "env": .object(env.mapValues { .string($0) }), "enable": .bool(true)])
        let rawStarted: Data
        do {
            rawStarted = try await client.rest("POST", "/api/mcp/catalog/install", query: query(profile), body: try? body.encoded())
        } catch let error as HTTPError where error.status == 404 || error.status == 410 {
            if let config = McpCatalog.builtInConfig(for: name) {
                try await mcpAdd(name, config: config, bearer: nil, profile: profile)
                await reloadMcp()
                return
            }
            if error.status == 410 {
                throw BotWriteError(title: String(localized: "Catalog Removed"), reason: McpCatalog.catalogRemovedReason)
            }
            throw error
        }
        let started = try json(rawStarted)
        guard started["background"]?.bool == true, let action = RosterText.trimmed(started["action"]) else {
            _ = try? await client.call("reload.mcp", ["confirm": true], timeout: .seconds(30))
            return
        }
        let deadline = Date().addingTimeInterval(10 * 60)
        while Date() < deadline {
            try await Task.sleep(for: pollInterval)
            let raw = try await client.rest("GET", "/api/actions/\(action)/status",
                                            query: [URLQueryItem(name: "lines", value: "1"), URLQueryItem(name: "profile", value: profile)], body: nil)
            let status = Self.status(try JSONValue.parse(raw), name: action)
            if !status.running {
                if status.exitCode != 0 { throw HTTPError(status: 500, body: #"{"detail":"\#(String(localized: "The install didn’t finish. See why on the computer running Hermes."))"}"#) }
                _ = try? await client.call("reload.mcp", ["confirm": true], timeout: .seconds(30))
                return
            }
        }
        throw HTTPError(status: 504, body: #"{"detail":"\#(String(localized: "The install is taking more than 10 minutes. It may still finish on the computer running Hermes."))"}"#)
    }
}

// MARK: - Connector directory copy

nonisolated extension McpCatalogEntry {
    private var listing: McpCatalog.Listing? {
        McpCatalog.listing(for: name) ?? connectorSlug.flatMap { McpCatalog.listing(for: $0) }
    }

    var categoryTitle: String { listing?.category.title ?? McpCatalog.Category.other.title }
    var purpose: String { listing?.purpose ?? McpCatalog.directoryDescription(description, name: name, slug: connectorSlug) }
    var examples: [String] { listing?.examples ?? [] }
    var featureTitle: String? { listing?.featureTitle }
    func detailPurpose(agentName: String) -> String { listing?.detail?(agentName) ?? purpose }
}

nonisolated extension McpCatalog {
    /// Keep the same short labels, descriptions and prompts when only the installed name is available.
    static let categoryTitles = Category.allCases.map(\.title)
    static func categoryTitle(for name: String) -> String? { listing(for: name)?.category.title }
    static func purpose(for name: String) -> String? { listing(for: name)?.purpose }
    static func examples(for name: String) -> [String] { listing(for: name)?.examples ?? [] }
    static func featureTitle(for name: String) -> String? { listing(for: name)?.featureTitle }

    /// Preserve vendor copy. Some catalogs return only a generated sentence repeating the app name.
    static func directoryDescription(_ description: String, name: String, slug: String?) -> String {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("use ") else { return text }
        func key(_ value: String) -> String { value.lowercased().filter { !" _-.".contains($0) } }
        let lower = key(text)
        for label in [name, slug ?? ""] where !label.isEmpty {
            let app = key(label)
            if lower == "use\(app)throughhermes" || lower == "use\(app)viahermes" {
                return String(localized: "View connection details")
            }
        }
        return text
    }

    /// Match a gateway's broad categories to the same filters as the curated catalog.
    static func directoryCategory(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if categoryTitles.contains(value) { return value }
        switch value.lowercased() {
        case "productivity", "project management", "automation", "calendar": return Category.productivity.title
        case "documents", "storage", "files", "knowledge", "notes": return Category.documents.title
        case "design", "creative": return Category.design.title
        case "development", "developer tools", "developer", "devtools", "engineering": return Category.development.title
        case "communication", "communications", "messaging", "email", "social": return Category.communications.title
        case "data", "database", "databases", "analytics", "research": return Category.data.title
        case "business", "sales", "finance", "marketing", "crm", "commerce": return Category.business.title
        case "lifestyle", "travel", "music", "fitness": return Category.lifestyle.title
        default: return Category.other.title
        }
    }

    fileprivate enum Category: CaseIterable, Sendable {
        case productivity, documents, design, development, communications, data, business, lifestyle, other

        var title: String {
            switch self {
            case .productivity: String(localized: "Productivity")
            case .documents: String(localized: "Documents")
            case .design: String(localized: "Design")
            case .development: String(localized: "Development")
            case .communications: String(localized: "Communications")
            case .data: String(localized: "Data")
            case .business: String(localized: "Business")
            case .lifestyle: String(localized: "Lifestyle")
            case .other: String(localized: "Other")
            }
        }
    }

    fileprivate struct Listing: Sendable {
        let category: Category
        let purpose: String
        let examples: [String]
        let featureTitle: String?
        let detail: (@Sendable (String) -> String)?

        init(_ category: Category, _ purpose: String, _ examples: [String],
             featureTitle: String? = nil, detail: (@Sendable (String) -> String)? = nil) {
            self.category = category
            self.purpose = purpose
            self.examples = examples
            self.featureTitle = featureTitle
            self.detail = detail
        }
    }

    /// Match only catalog IDs and known aliases. A custom server keeps its own description.
    fileprivate static func listing(for name: String) -> Listing? {
        var id = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if id.hasSuffix("_mcp") || id.hasSuffix("-mcp") { id.removeLast(4) }
        if let exact = listings[id] { return exact }
        switch id {
        case "google_calendar", "google-calendar", "google calendar", "gcalendar": return listings["googlecalendar"]
        case "google_drive", "google-drive", "google drive", "gdrive": return listings["googledrive"]
        case "google_docs", "google-docs", "google docs": return listings["googledocs"]
        case "google_sheets", "google-sheets", "google sheets": return listings["googlesheets"]
        case "google_meet", "google-meet", "google meet": return listings["googlemeet"]
        case "microsoft_teams", "microsoft-teams", "microsoft teams", "teams": return listings["microsoftteams"]
        case "shop_pay", "shop pay": return listings["shop"]
        case "filesystem", "file_system", "file-system": return listings["files"]
        case "better_stack", "better stack": return listings["betterstack"]
        case "prisma": return listings["prisma-postgres"]
        case "n8n": return listings["n8n-official"]
        case "huggingface", "hugging face": return listings["hugging_face"]
        case "monday.com": return listings["monday"]
        case "wordpress", "wordpress.com": return listings["wordpress-com"]
        default: return nil
        }
    }

    private static let listings: [String: Listing] = [
        // Productivity
        "asana": .init(.productivity, String(localized: "Track project progress and ownership"),
            [String(localized: "Which tasks have no assignee?"), String(localized: "Summarize progress on this project")],
            featureTitle: String(localized: "Find tasks that still need an owner")),
        "browser": .init(.productivity, String(localized: "Read web pages and compare information"),
            [String(localized: "Summarize the main points of this page"), String(localized: "Compare the features on these two pages")]),
        "calendly": .init(.productivity, String(localized: "Review bookings and invitees"),
            [String(localized: "List next week’s bookings"), String(localized: "Who’s invited to this event?")]),
        "clickup": .init(.productivity, String(localized: "Find tasks and project documents"),
            [String(localized: "Which tasks are due this week?"), String(localized: "Summarize this project brief")]),
        "googlecalendar": .init(.productivity, String(localized: "Check meetings and find free time"),
            [String(localized: "What meetings do I have today?"), String(localized: "Find a free slot tomorrow afternoon")],
            featureTitle: String(localized: "Find time for focused work"),
            detail: { agentName in String(localized: "Let \(agentName) check your Google Calendar for overlapping meetings and blocks of free time.") }),
        "monday": .init(.productivity, String(localized: "Review boards and project progress"),
            [String(localized: "Summarize the status of each group"), String(localized: "Which items have no owner?")]),
        "n8n-official": .init(.productivity, String(localized: "Find automation workflows"),
            [String(localized: "Which workflows can I use?"), String(localized: "What inputs does this workflow need?")]),
        "trello": .init(.productivity, String(localized: "Review boards, cards, and due dates"),
            [String(localized: "Which cards are due this week?"), String(localized: "Summarize the work in progress on this board")],
            featureTitle: String(localized: "Plan the week around upcoming deadlines")),
        "todoist": .init(.productivity, String(localized: "Review tasks and plan your day"),
            [String(localized: "Sort today’s tasks by priority"), String(localized: "Which tasks are due tomorrow?")],
            featureTitle: String(localized: "Plan today’s tasks by priority"),
            detail: { agentName in String(localized: "Let \(agentName) review your Todoist projects and suggest a plan based on deadlines and priorities.") }),
        // Documents
        "airtable": .init(.documents, String(localized: "Look up tables and summarize records"),
            [String(localized: "Summarize new records this month"), String(localized: "Find records with no status")],
            featureTitle: String(localized: "Turn this month’s records into a report")),
        "confluence": .init(.documents, String(localized: "Find team guides and project pages"),
            [String(localized: "Summarize the project overview"), String(localized: "Find the latest onboarding guide")]),
        "craft": .init(.documents, String(localized: "Find notes and organize tasks"),
            [String(localized: "Summarize this week’s project notes"), String(localized: "List unfinished tasks in this document")]),
        "dropbox": .init(.documents, String(localized: "Find and read files in the cloud"),
            [String(localized: "Find files shared this week"), String(localized: "Summarize the latest report upload")]),
        "files": .init(.documents, String(localized: "Find and read local files"),
            [String(localized: "List the documents in this folder"), String(localized: "Summarize this file in three points")]),
        "googledocs": .init(.documents, String(localized: "Read documents and extract key points"),
            [String(localized: "Summarize the latest project proposal"), String(localized: "List open questions in this draft")]),
        "googledrive": .init(.documents, String(localized: "Find files and summarize shared material"),
            [String(localized: "Find recently updated project files"), String(localized: "Summarize the documents in the shared folder")],
            featureTitle: String(localized: "Find the latest draft in a shared folder")),
        "googlesheets": .init(.documents, String(localized: "Look up cells and summarize tables"),
            [String(localized: "Summarize this sheet by month"), String(localized: "Which rows have a missing date?")],
            featureTitle: String(localized: "Spot missing dates in a spreadsheet")),
        "notion": .init(.documents, String(localized: "Search pages and organize meeting notes"),
            [String(localized: "Pull action items from last week’s meeting notes"), String(localized: "Find open questions in the project docs")],
            featureTitle: String(localized: "Turn weekly meeting notes into tasks"),
            detail: { agentName in String(localized: "Let \(agentName) find information in the Notion pages you choose and turn key decisions into a checklist.") }),
        "wordpress-com": .init(.documents, String(localized: "Review posts, drafts, and comments"),
            [String(localized: "List drafts updated this week"), String(localized: "Summarize recent comments on this post")]),
        // Design
        "canva": .init(.design, String(localized: "Find posters and presentations"),
            [String(localized: "Find the poster from the last presentation"), String(localized: "List this month’s presentations")]),
        "cloudinary": .init(.design, String(localized: "Find media and adjust image sizes"),
            [String(localized: "Find recently uploaded images"), String(localized: "Show a square thumbnail of this image")]),
        "comfy-cloud": .init(.design, String(localized: "Create images, video, and audio"),
            [String(localized: "Create a line drawing of a plant"), String(localized: "Make a short clip of clouds drifting by")]),
        "figma": .init(.design, String(localized: "Review designs and component styles"),
            [String(localized: "Summarize the design changes on this page"), String(localized: "List the button styles in this design")],
            featureTitle: String(localized: "Turn designs into component specs"),
            detail: { agentName in String(localized: "Let \(agentName) review the frames you select in Figma and list the styles and spacing developers need.") }),
        "gamma": .init(.design, String(localized: "Create slides, documents, and sites"),
            [String(localized: "Turn this outline into a short presentation"), String(localized: "Draft a project overview from these notes")]),
        "miro": .init(.design, String(localized: "Summarize whiteboard discussions"),
            [String(localized: "Group the ideas on this board"), String(localized: "Extract action items from the discussion")]),
        "unreal-engine": .init(.design, String(localized: "Work with scenes in the local editor"),
            [String(localized: "List objects in the current scene"), String(localized: "Summarize the lighting setup in this scene")]),
        "webflow": .init(.design, String(localized: "Review site pages and CMS collections"),
            [String(localized: "List pages on this site"), String(localized: "Summarize the fields in this collection")]),
        // Development
        "atlassian": .init(.development, String(localized: "Find Jira issues and Confluence pages"),
            [String(localized: "List the open issues in this sprint"), String(localized: "Summarize the release notes in Confluence")]),
        "aws-knowledge": .init(.development, String(localized: "Look up AWS guides and API references"),
            [String(localized: "Find the guide to S3 storage classes"), String(localized: "Explain the parameters for this API")]),
        "betterstack": .init(.development, String(localized: "Review service uptime and incidents"),
            [String(localized: "Which monitors reported downtime this week?"), String(localized: "Summarize the most recent incident")]),
        "buildkite": .init(.development, String(localized: "Check builds and test results"),
            [String(localized: "Which tests failed in the latest build?"), String(localized: "Compare the last two pipeline runs")]),
        "circleci": .init(.development, String(localized: "Review build logs and failed jobs"),
            [String(localized: "Why did the last build fail?"), String(localized: "Summarize the failing steps in this job")]),
        "cloudflare": .init(.development, String(localized: "Check domains and site settings"),
            [String(localized: "List the domains in my account"), String(localized: "Summarize this site’s caching settings")]),
        "context7": .init(.development, String(localized: "Find library docs and code examples"),
            [String(localized: "Find usage examples for this library version"), String(localized: "What options does this function accept?")]),
        "datadog": .init(.development, String(localized: "Review service logs and monitors"),
            [String(localized: "Summarize service errors in the last hour"), String(localized: "Which monitors are alerting now?")]),
        "deepwiki": .init(.development, String(localized: "Explore public repositories"),
            [String(localized: "Explain how this project is organized"), String(localized: "Where does this project load its settings?")]),
        "github": .init(.development, String(localized: "Review code changes and open issues"),
            [String(localized: "Summarize changes merged this week"), String(localized: "List pull requests waiting for review")],
            featureTitle: String(localized: "Catch up on this week’s code changes"),
            detail: { agentName in String(localized: "Let \(agentName) summarize merged changes in your GitHub repositories and flag pull requests that still need review.") }),
        "gitlab": .init(.development, String(localized: "Review merge requests and pipelines"),
            [String(localized: "List merge requests awaiting review"), String(localized: "Which pipelines failed today?")]),
        "globalping": .init(.development, String(localized: "Check your site’s response times"),
            [String(localized: "Compare my site’s load time across regions"), String(localized: "Summarize this latency report")]),
        "grafana": .init(.development, String(localized: "Review dashboards and alerts"),
            [String(localized: "Summarize the busiest time on this chart"), String(localized: "Which alerts are still active?")]),
        "hugging_face": .init(.development, String(localized: "Find models, datasets, and papers"),
            [String(localized: "Find models for summarizing Chinese text"), String(localized: "Summarize the dataset card")]),
        "jira": .init(.development, String(localized: "Review issues and sprint progress"),
            [String(localized: "Which issues are blocking this sprint?"), String(localized: "Group open issues by assignee")],
            featureTitle: String(localized: "Find what’s holding up the sprint")),
        "linear": .init(.development, String(localized: "Track issues, bugs, and cycles"),
            [String(localized: "What’s left in the current cycle?"), String(localized: "Summarize unresolved bugs")],
            featureTitle: String(localized: "See what’s left in this cycle")),
        "microsoft-learn": .init(.development, String(localized: "Find Microsoft guides and code samples"),
            [String(localized: "Find the quickstart guide for this Azure service"), String(localized: "Show a .NET example for this API")]),
        "netlify": .init(.development, String(localized: "Check sites and deploys"),
            [String(localized: "Which sites were deployed this week?"), String(localized: "Check the latest deploy for this site")]),
        "postman": .init(.development, String(localized: "Find API collections and environments"),
            [String(localized: "List collections in this workspace"), String(localized: "Summarize the requests in this collection")]),
        "railway": .init(.development, String(localized: "Review services and deployments"),
            [String(localized: "List the services in this project"), String(localized: "Check the latest deployment status")]),
        "semgrep": .init(.development, String(localized: "Review code scan reports"),
            [String(localized: "Summarize the latest scan report"), String(localized: "Group the reported findings by status")]),
        "sentry": .init(.development, String(localized: "Investigate errors and their impact"),
            [String(localized: "List the three errors with the widest impact"), String(localized: "Check errors in the latest release")]),
        "twilio-docs": .init(.development, String(localized: "Find Twilio guides and examples"),
            [String(localized: "Find the messaging quickstart guide"), String(localized: "Explain the delivery statuses in the docs")]),
        "vercel": .init(.development, String(localized: "Check deployments and logs"),
            [String(localized: "Which projects were deployed today?"), String(localized: "Summarize the latest build errors")]),
        // Communications
        "discord": .init(.communications, String(localized: "Find channel messages and recap conversations"),
            [String(localized: "Summarize the latest announcements"), String(localized: "Which questions came up in this channel?")]),
        "fireflies": .init(.communications, String(localized: "Review transcripts and action items"),
            [String(localized: "Summarize the last team meeting"), String(localized: "Who agreed to handle each follow-up?")]),
        "gmail": .init(.communications, String(localized: "Find emails and summarize conversations"),
            [String(localized: "Summarize today’s unread emails"), String(localized: "List emails that need my reply")],
            featureTitle: String(localized: "Find the emails that need a reply today")),
        "googlemeet": .init(.communications, String(localized: "Find meetings and review participants"),
            [String(localized: "Find my latest team meeting"), String(localized: "Who attended this meeting?")]),
        "instagram": .init(.communications, String(localized: "Review posts and comments"),
            [String(localized: "List posts from the past week"), String(localized: "Summarize the comments on this post")]),
        "intercom": .init(.communications, String(localized: "Review support chats and tickets"),
            [String(localized: "Summarize the customer’s latest question"), String(localized: "Group unresolved tickets by topic")]),
        "microsoftteams": .init(.communications, String(localized: "Review team chats and channel discussions"),
            [String(localized: "What did we decide in this discussion?"), String(localized: "List follow-ups from this channel")]),
        "slack": .init(.communications, String(localized: "Find messages and summarize discussions"),
            [String(localized: "Summarize today’s discussion in this channel"), String(localized: "What decisions did we make in this thread?")],
            featureTitle: String(localized: "Catch up on decisions in a busy channel")),
        "telegram": .init(.communications, String(localized: "Review messages and group discussions"),
            [String(localized: "Summarize today’s group discussion"), String(localized: "Which messages mention the delivery date?")]),
        "whatsapp": .init(.communications, String(localized: "Find messages and follow up on conversations"),
            [String(localized: "Summarize this conversation"), String(localized: "Which questions still need an answer?")]),
        "zoom": .init(.communications, String(localized: "Review upcoming meetings and invitations"),
            [String(localized: "List my upcoming meetings"), String(localized: "Find the invite for the next team meeting")]),
        // Data
        "ahrefs": .init(.data, String(localized: "Explore keyword rankings and backlinks"),
            [String(localized: "Which keywords bring the most traffic to this site?"), String(localized: "List the top sites linking to this page")],
            featureTitle: String(localized: "Find the keywords driving search traffic")),
        "algolia": .init(.data, String(localized: "Review search indexes and analytics"),
            [String(localized: "List the available search indexes"), String(localized: "Which searches returned no results?")]),
        "amplitude": .init(.data, String(localized: "Review product metrics and experiments"),
            [String(localized: "Summarize changes on this dashboard"), String(localized: "Compare results across experiment groups")],
            featureTitle: String(localized: "Compare results across experiment groups")),
        "mixpanel": .init(.data, String(localized: "Review funnels and retention"),
            [String(localized: "Which step loses the most users?"), String(localized: "Compare retention over the past two weeks")]),
        "motherduck": .init(.data, String(localized: "Query cloud tables with SQL"),
            [String(localized: "List tables in this database"), String(localized: "Count records by month in this table")]),
        "neon": .init(.data, String(localized: "Review Postgres projects and branches"),
            [String(localized: "List branches in this project"), String(localized: "Which tables are on the main branch?")]),
        "prisma-postgres": .init(.data, String(localized: "Review Postgres databases"),
            [String(localized: "List my available databases"), String(localized: "Which databases belong to this project?")]),
        "supabase": .init(.data, String(localized: "Explore database tables and storage"),
            [String(localized: "List tables in this project"), String(localized: "Which storage buckets are available?")]),
        "twelve-data": .init(.data, String(localized: "Look up historical market prices"),
            [String(localized: "Show last week’s closing prices"), String(localized: "Summarize last month’s exchange rates")]),
        "wolfram": .init(.data, String(localized: "Solve math problems and convert units"),
            [String(localized: "Convert 12 miles to kilometers"), String(localized: "Find the roots of this equation")]),
        // Business
        "attio": .init(.business, String(localized: "Find customer records and notes"),
            [String(localized: "Summarize the latest notes for this account"), String(localized: "List new contacts added this week")]),
        "close": .init(.business, String(localized: "Review sales leads and conversations"),
            [String(localized: "Which opportunities changed this week?"), String(localized: "Summarize recent calls with this customer")]),
        "klaviyo": .init(.business, String(localized: "Review campaigns and audience data"),
            [String(localized: "Compare open rates for recent campaigns"), String(localized: "Which audiences did this campaign reach?")]),
        "paypal": .init(.business, String(localized: "Find payments and subscriptions"),
            [String(localized: "Which invoices are still unpaid?"), String(localized: "List active subscriptions")]),
        "plaid": .init(.business, String(localized: "Review integrations and usage"),
            [String(localized: "Summarize recent API usage"), String(localized: "Which connections need attention?")]),
        "rentahuman": .init(.business, String(localized: "Find people for in-person tasks"),
            [String(localized: "Find people who can help with a local pickup"), String(localized: "Compare the skills listed in these profiles")]),
        "robinhood": .init(.business, String(localized: "Review holdings and order history"),
            [String(localized: "List my recent orders by status"), String(localized: "Show my current holdings")]),
        "shop": .init(.business, String(localized: "Find products and track orders"),
            [String(localized: "Compare prices for these items"), String(localized: "Which of my recent orders have shipped?")]),
        "shopify": .init(.business, String(localized: "Look up products and track store orders"),
            [String(localized: "Which orders are waiting to ship?"), String(localized: "Summarize recent orders by product")]),
        "square": .init(.business, String(localized: "Review products, orders, and payments"),
            [String(localized: "Summarize today’s orders"), String(localized: "List products in this category")]),
        "stripe": .init(.business, String(localized: "Look up payments and invoices"),
            [String(localized: "List outstanding invoices this month"), String(localized: "Summarize recent payments by currency")]),
        // Lifestyle
        "alltrails": .init(.lifestyle, String(localized: "Find trails and compare reviews"),
            [String(localized: "Find short hikes for beginners"), String(localized: "Summarize recent reviews for this trail")]),
        "indeed": .init(.lifestyle, String(localized: "Find jobs and compare requirements"),
            [String(localized: "Find remote design roles"), String(localized: "Compare the skills these roles require")]),
        "kiwi": .init(.lifestyle, String(localized: "Compare flights and itineraries"),
            [String(localized: "Find nonstop flights for my trip"), String(localized: "Compare the layovers on these routes")]),
        "spotify": .init(.lifestyle, String(localized: "Find songs, albums, and playlists"),
            [String(localized: "Find playlists for focused work"), String(localized: "Which artists are in this playlist?")]),
        "strava": .init(.lifestyle, String(localized: "Review activities and training trends"),
            [String(localized: "How far did I run this week?"), String(localized: "Compare my last two rides")]),
        "trivago": .init(.lifestyle, String(localized: "Find hotels and compare prices"),
            [String(localized: "Find hotels for my travel dates"), String(localized: "Compare nightly rates at these hotels")]),
    ]
}
