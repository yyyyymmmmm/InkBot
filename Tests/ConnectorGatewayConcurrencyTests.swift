import Foundation
import Synchronization
import Testing
@testable import InkBot

@MainActor struct ConnectorGatewayConcurrencyTests {
    @Test func rapidToggleDiscoversOnlyAfterFinalEnableWithoutAView() async throws {
        let client = BotsFakeGatewayClient()
        let release = Gate()
        client.onREST { _, _, _, _ in
            _ = await release.wait()
            return Data("{}".utf8)
        }
        client.on("reload.mcp") { _ in [:] }
        client.on("mcp.servers.list") { _ in ["servers": [["name": "mail", "enabled": true]]] }
        client.on("mcp.servers.test") { _ in ["ok": true, "tools": [["name": "send"]]] }
        let parent = CapabilitiesModel(services: CapabilitiesFakeServices(CapabilitiesStore(client: client)),
                                       profile: "otto", tab: .connectors)
        let server = McpServer(name: "mail", transport: "http", enabled: true, source: "config", plugin: nil,
                               status: "connected", tools: 1, auth: nil, url: nil, command: nil, hasHeaders: false)
        parent.servers = [server]
        let page = ConnectorPageModel(parent: parent, server: server)
        page.setEnabled(false)
        let started = await eventually { !client.restCalls.isEmpty }
        #expect(started)
        page.setEnabled(true)
        page.setEnabled(false)
        page.setEnabled(true)
        #expect(!page.confirmedEnabled)
        #expect(client.calls("mcp.servers.test").isEmpty)
        release.open()
        let loaded = await eventually { page.toolsState == .loaded }
        #expect(loaded)
        let writes = try client.restCalls.compactMap { call -> Bool? in
            guard call.method == "PUT", let body = call.body else { return nil }
            return try JSONValue.parse(body)["enabled"]?.bool
        }
        #expect(writes == [false, true])
        #expect(client.calls("mcp.servers.test").count == 1)
        #expect(page.confirmedEnabled)
    }
}
