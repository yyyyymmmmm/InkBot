import CoreLocation
import Foundation
import Testing
@testable import InkBot

@MainActor struct LocationAccessTests {
    @Test func precisionNeedsAnExplicitRequestAndScope() {
        for asked in [nil, "city", "invalid", "locked"] as [String?] {
            #expect(LocationAccess.precision(asked, scopes: ["exact"]) == "city")
        }
        #expect(LocationAccess.precision("exact", scopes: ["city"]) == "city")
        #expect(LocationAccess.precision("exact", scopes: ["locked"]) == nil)
        #expect(LocationAccess.precision("address", scopes: ["exact"]) == "address")
        #expect(LocationAccess.precision("exact", scopes: ["exact"]) == "exact")
        #expect(LocationAccess.accuracy(for: "city") == kCLLocationAccuracyReduced)
        #expect(LocationAccess.accuracy(for: "exact") == kCLLocationAccuracyBest)
    }

    @Test func manualCityIsLocalAndNotReportedAsADeviceFix() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(LocationAccess.manualCity("  \n", defaults: defaults) == nil)
        let answer = try #require(LocationAccess.manualCity("  Demo City  ", defaults: defaults))
        #expect(answer == .done(["precision": "city", "source": "manual", "place": .object(["city": "Demo City"])]))
        #expect(LocationAccess.savedCity(in: defaults) == "Demo City")
        LocationAccess.forgetCity(in: defaults)
        #expect(LocationAccess.savedCity(in: defaults) == nil)
    }
}