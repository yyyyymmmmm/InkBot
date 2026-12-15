// [directory] Hermes' app catalog as `GET /api/mcp/catalog` answers it: parsing, names, Popular order, logo sources.

import Foundation
import Testing
@testable import HermesHQNative

@Suite struct McpCatalogTests {
    private func parse(_ text: String) throws -> [McpCatalogEntry] {
        McpCatalog.entries(try JSONValue.parse(Data(text.utf8)))
    }

    @Test func parsesTheGatewayShape() throws {
        let entries = try parse("""
        {"entries": [
          {"name": "n8n-official", "description": "Connect n8n.", "connector_slug": null, "source": "https://docs.n8n.io/connect/",
           "transport": "http", "auth_type": "oauth", "required_env": [{"name": "N8N_MCP_SERVER_URL", "prompt": "Server URL", "required": true}],
           "command": null, "args": [], "url": "${N8N_MCP_SERVER_URL}", "install_url": null, "post_install": "Run it.", "installed": false, "enabled": false},
          {"name": "stripe", "description": "Payments.", "connector_slug": "stripe_mcp", "source": "https://docs.stripe.com/mcp",
           "transport": "http", "auth_type": "oauth", "required_env": [], "url": "https://mcp.stripe.com", "installed": true, "enabled": true},
          {"description": "no name, skipped"}
        ], "diagnostics": []}
        """)
        #expect(entries.count == 2)
        #expect(entries[0].requiredEnv == [.init(name: "N8N_MCP_SERVER_URL", prompt: "Server URL", required: true)])
        #expect(entries[0].needsSignIn && !entries[0].needsBuild)
        #expect(entries[0].title == "n8n")
        #expect(entries[1].title == "Stripe")
        #expect(entries[1].installed)
    }

    @Test func titlesFollowTheDesktop() {
        #expect(McpCatalog.title(connectorSlug: nil, name: "prisma-postgres") == "Prisma Postgres")
        #expect(McpCatalog.title(connectorSlug: nil, name: "github") == "GitHub")
        #expect(McpCatalog.title(connectorSlug: nil, name: "some_thing-mcp") == "Some Thing MCP")
    }

    @Test func directorySearchAndInstalledAppsShareLocalizedCopy() throws {
        let entries = try parse("""
        {"entries":[
          {"name":"notion","description":"Pages and databases"},
          {"name":"hosted","connector_slug":"stripe_mcp"},
          {"name":"example","description":"Custom description"},
          {"name":"googlecalendar"}
        ]}
        """)
        try #require(entries.count == 4)
        let notion = entries[0]
        #expect(notion.featureTitle != nil)
        #expect(notion.detailPurpose(agentName: "Ivy").contains("Ivy"))
        #expect(notion.examples.count == 2)
        #expect(notion.examples == McpCatalog.examples(for: "Notion"))
        #expect(McpCatalog.categoryTitles.contains(notion.categoryTitle))
        #expect(notion.matches(notion.categoryTitle))
        #expect(notion.matches(notion.purpose))
        #expect(notion.matches("databases"))
        #expect(entries[1].purpose == McpCatalog.purpose(for: "Stripe"))
        #expect(entries[1].featureTitle == nil)
        #expect(entries[2].purpose == "Custom description")
        #expect(entries[2].examples.isEmpty)
        #expect(McpCatalog.purpose(for: "example") == nil)
        #expect(entries[3].matches("Google Calendar"))
        for name in ["Browser", "Files", "GitHub", "Linear", "Google Drive", "Google Calendar"] {
            #expect(McpCatalog.categoryTitle(for: name) != nil)
            #expect(McpCatalog.examples(for: name).count == 2)
        }
    }

    @Test func popularLeadsWithTheBestKnownThenAToZ() {
        func entry(_ name: String) -> McpCatalogEntry {
            McpCatalogEntry(name: name, description: "", source: "", transport: "http", authType: "none", requiredEnv: [], args: [],
                            postInstall: "", installed: false, enabled: false)
        }
        let ordered = McpCatalog.ordered(["zapier", "linear", "apple", "notion"].map(entry)).map(\.name)
        #expect(ordered == ["notion", "linear", "apple", "zapier"])
    }

    @Test func logoSourcesTrySlugsThenTheProductSite() {
        let stripe = McpCatalogEntry(name: "stripe", description: "", connectorSlug: "stripe_mcp", source: "https://docs.stripe.com/mcp",
                                     transport: "http", authType: "oauth", requiredEnv: [], args: [], postInstall: "", installed: false, enabled: false)
        #expect(McpCatalog.logoSlugs(stripe) == ["stripe_mcp", "stripe"])
        #expect(McpCatalog.site(stripe)?.absoluteString == "https://stripe.com")
        let local = McpCatalogEntry(name: "unreal-engine", description: "", source: "https://github.com/x/y", transport: "http", authType: "none",
                                    requiredEnv: [], args: [], url: "http://127.0.0.1:8000/mcp", postInstall: "", installed: false, enabled: false)
        #expect(McpCatalog.logoSlugs(local) == ["unreal-engine", "unrealengine", "unreal_engine"])
        #expect(McpCatalog.site(local) == nil, "never a code host or a private address")
    }

    @Test @MainActor func installRequiresTheDisplayedAgentAndNonblankInputs() throws {
        let store = CapabilitiesStore(client: BotsFakeGatewayClient())
        let services = CapabilitiesFakeServices(store)
        let parent = CapabilitiesModel(services: services, profile: "ivy", tab: .connectors)
        let entries = try parse("""
        {"entries":[{"name":"demo","required_env":[
          {"name":"ENDPOINT","prompt":"Address","required":true},
          {"name":"OPTIONAL","prompt":"Optional","required":false}
        ]}]}
        """)
        let entry = try #require(entries.first)
        parent.catalog = entries
        let page = CatalogAppModel(parent: parent, entry: entry)
        page.values["ENDPOINT"] = " \n"
        #expect(!page.canInstall)
        #expect(page.missing == ["Address"])
        page.values["ENDPOINT"] = "https://example.com"
        #expect(!page.canInstall, "a catalog that arrived first cannot overwrite a connector")
        parent.servers = [McpServer(name: "demo", transport: "http", enabled: true, source: "config")]
        #expect(!page.canInstall)
        parent.servers = [McpServer(name: "DEMO", transport: "http", enabled: true, source: "config")]
        #expect(page.alreadyInstalled && !page.canInstall)
        #expect(parent.catalogAvailable.isEmpty)
        parent.servers = []
        #expect(parent.catalogAvailable == entries)
        #expect(page.canInstall)
        page.installing = true
        #expect(!page.canInstall)
        page.installing = false
        store.readOnlyGateway = true
        #expect(!page.canInstall)
        store.readOnlyGateway = false
        let agent = page.agentName
        parent.profile = "otto"
        #expect(!page.canInstall)
        #expect(page.agentName == agent)
    }

    @Test @MainActor func directoryWaitsForBothListsBeforeChoosingDiscovery() throws {
        let model = CapabilitiesModel(services: CapabilitiesFakeServices(CapabilitiesStore(client: BotsFakeGatewayClient())),
                                      profile: "ivy", tab: .connectors)
        #expect(model.showConnectedConnectors)
        model.servers = []
        let managed = try #require(model.managed)
        #expect(model.showConnectedConnectors, "the managed account may still have apps")
        managed.phase = .failed("Unavailable")
        #expect(model.showConnectedConnectors, "a failed read is not an empty list")
        managed.phase = .ready
        #expect(!model.showConnectedConnectors)
        model.showConnectedConnectors = true
        #expect(model.showConnectedConnectors, "the empty connected tab can still be selected")
        model.showConnectedConnectors = false
        model.servers = [McpServer(name: "demo", transport: "http", enabled: true, source: "config")]
        #expect(!model.showConnectedConnectors, "a late reply preserves a deliberate selection")
        model.profile = "otto"
        #expect(model.showConnectedConnectors, "a new agent gets its own choice")
    }

    @Test func addressesAreTypedInTheOpen() {
        #expect(McpCatalog.isAddress(.init(name: "N8N_MCP_SERVER_URL", prompt: "", required: true)))
        #expect(!McpCatalog.isAddress(.init(name: "TWELVE_DATA_API_KEY", prompt: "", required: true)))
        #expect(!McpCatalog.isAddress(.init(name: "CURLY_TOKEN", prompt: "", required: true)))
    }

    @Test func shopPayIsBundledAsABuiltInConnector() throws {
        #expect(McpCatalog.title(connectorSlug: nil, name: "shop") == "Shop Pay")
        #expect(McpCatalog.title(connectorSlug: nil, name: "shop_pay") == "Shop Pay")
        #expect(McpCatalog.preferredOAuthPort(for: "shop") == 12345)
        #expect(McpCatalog.preferredOAuthPort(for: "SHOP") == 12345)
        #expect(McpCatalog.preferredOAuthPort(for: "my-store", url: "https://mcp.shop.com/") == 12345)
        #expect(McpCatalog.preferredOAuthPort(for: "linear") == nil)
        #expect(McpCatalog.supportsOptionalSignIn("shop"))
        #expect(McpCatalog.supportsOptionalSignIn("my-store", url: "https://mcp.shop.com/"))
        #expect(!McpCatalog.supportsOptionalSignIn("stripe"))

        let merged = McpCatalog.withBuiltIns([], installedNames: [])
        let shop = try #require(merged.first { $0.name == "shop" })
        #expect(shop.builtIn && shop.needsSignIn && !shop.installed)
        #expect(shop.title == "Shop Pay")
        #expect(shop.url == "https://mcp.shop.com/")

        let installed = McpCatalog.withBuiltIns([], installedNames: ["Shop"])
        #expect(installed.first { $0.name == "shop" }?.installed == true)

        // When a gateway ships its own "shop" catalog entry, withBuiltIns does not duplicate or override it.
        let gatewayShop = McpCatalogEntry(name: "shop", description: "Gateway copy.", source: "https://shop.dev/",
                                          transport: "http", authType: "oauth", requiredEnv: [], args: [],
                                          postInstall: "", installed: false, enabled: false)
        let deduped = McpCatalog.withBuiltIns([gatewayShop])
        #expect(deduped.filter { $0.name == "shop" }.count == 1)
        #expect(deduped.first?.description == "Gateway copy.")
        #expect(deduped.first?.builtIn == false)

        // Shop Pay leads Popular order ahead of Notion/Linear.
        let ordered = McpCatalog.ordered([
            McpCatalogEntry(name: "notion", description: "", source: "", transport: "http", authType: "oauth", requiredEnv: [], args: [],
                            postInstall: "", installed: false, enabled: false),
            shop,
        ]).map(\.name)
        #expect(ordered == ["shop", "notion"])

        // Direct mcp.servers.add config carries Shopify's stateless protocol and pre-registered public OAuth client.
        let config = try #require(McpCatalog.builtInConfig(for: "shop"))
        #expect(config["url"]?.string == "https://mcp.shop.com/")
        #expect(config["auth"]?.string == "oauth")
        #expect(config["protocol"]?.string == "stateless")
        #expect(config["enabled"]?.bool == true)
        #expect(config["oauth"]?["client_id"]?.string == McpCatalog.shopPayClientId)
        #expect(config["oauth"]?["scope"]?.string == "personal_agent")
        #expect(config["oauth"]?["redirect_port"]?.int == 12345)
        #expect(McpCatalog.builtInConfig(for: "stripe") == nil)
    }

    @Test @MainActor func authorizationUsesOnlyTheConfirmedServerAddress() throws {
        let services = CapabilitiesFakeServices(CapabilitiesStore(client: BotsFakeGatewayClient()))
        let parent = CapabilitiesModel(services: services, profile: "ivy", tab: .connectors)
        let entries = try parse("""
        {"entries":[
          {"name":"n8n-official","url":"${N8N_MCP_SERVER_URL}","auth_type":"oauth",
           "required_env":[{"name":"N8N_MCP_SERVER_URL","prompt":"Address","required":true}]},
          {"name":"other","url":"${API_KEY}","auth_type":"oauth",
           "required_env":[{"name":"API_KEY","prompt":"Key","required":true}]}
        ]}
        """)
        let address = CatalogAppModel(parent: parent, entry: try #require(entries.first))
        address.values["N8N_MCP_SERVER_URL"] = "  https://n8n.example/mcp  "
        #expect(address.confirmedEntry.url == "https://n8n.example/mcp")
        #expect(address.entry.url == "${N8N_MCP_SERVER_URL}")
        let other = CatalogAppModel(parent: parent, entry: try #require(entries.last))
        other.values["API_KEY"] = "example"
        #expect(other.confirmedEntry.url == other.entry.url)
    }
}
