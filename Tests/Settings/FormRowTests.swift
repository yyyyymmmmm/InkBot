import SwiftUI
import Testing
import UIKit
@testable import InkBot

@MainActor
struct FormRowTests {

    @Test func responsiveRowsRespectOneGapAndStackAtLargeTextSizes() {
        func measure(_ width: CGFloat, size: DynamicTypeSize = .large) -> CGSize {
            let row = InkBotResponsiveRow(spacing: 12, verticalSpacing: 8) {
                Color.clear.frame(width: 124, height: 22)
            } trailing: {
                Color.clear.frame(width: 80, height: 44)
            }
            .environment(\.dynamicTypeSize, size)
            return UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: width, height: 500))
        }
        // 124 + 12 + 80. A second copy of the gap would needlessly move the action below.
        #expect(measure(220).height <= 45)
        #expect(measure(210).height >= 73)
        #expect(measure(500, size: .accessibility2).height >= 73)
    }

    @Test func multilineValuesDoNotCompeteWithTheirLabelsInWidePanes() {
        let single = height(value: "On", width: 900)
        let multiple = height(value: "First line\nSecond line", width: 900)
        #expect(multiple > 2 * single)
    }

    @Test func shortEmptyPageStaysInsideTheWindow() {
        let content = InkBotEmptyStateView(symbol: "tray", title: "No results",
                                          text: String(repeating: "Adjust this filter. ", count: 12)) {
            Text("Try again")
        }.environment(\.dynamicTypeSize, .accessibility2)
        let host = UIHostingController(rootView: content)
        let size = host.sizeThatFits(in: CGSize(width: 240, height: 160))
        #expect(size.width <= 241 && size.height <= 161)
        #expect(size.height > 0)
    }

    @Test func onlyRowsWithValuesSetTheGroupWidth() {
        let font = UIFont.preferredFont(forTextStyle: .body)
        let short = [("Model", "Sonnet" as String?)]
        let measured = InkBotFormMeasure.inlineWidth(short, font: font, gap: 12)
        let noDetails: [(String, String?)] = [("A long heading with no value", nil), ("Another title without a value", "")]
        #expect(InkBotFormMeasure.inlineWidth(short + noDetails, font: font, gap: 12) == measured)
        let longer = [("Utility Model", "Auto · Claude Haiku 4" as String?)]
        #expect(InkBotFormMeasure.inlineWidth(short + longer, font: font, gap: 12) > measured)
        #expect(InkBotFormMeasure.inlineWidth(longer + short, font: font, gap: 12)
                == InkBotFormMeasure.inlineWidth(short + longer, font: font, gap: 12))
        #expect(InkBotFormMeasure.inlineWidth(short, font: font, gap: 12, minimum: 520) == 520)
    }

    /// A short value must follow its longer neighbor, even though the short pair could fit.
    @Test func relatedValuesStackTogetherWhileMissingValuesKeepOneLine() {
        let other = String(repeating: "long ", count: 20)
        let width: CGFloat = 440
        let alone = height(value: "On", width: width)
        let grouped = height(value: "On", width: width, neighbor: other)
        #expect(grouped > alone)
        #expect(height(value: "On", width: 3_000, neighbor: other) == alone)
        #expect(height(value: nil, width: width, neighbor: other) < grouped)
        #expect(height(value: "", width: width, neighbor: other) == height(value: nil, width: width, neighbor: other))
    }

    #if !targetEnvironment(macCatalyst)
    @Test func groupedSettingsRowsKeepOneHeightAcrossControlTypes() async throws {
        let page = InkBotSettingsList {
            Section {
                NavRow(title: "Models", systemImage: "cpu", value: "12 models") {}
                Toggle(isOn: .constant(true)) {
                    SettingsRowLabel(title: "Sound", systemImage: "speaker.wave.2")
                }
                ValueRow(title: "Voice", value: nil, systemImage: "mic") {}
            }
            Section {
                NavRow(title: "Tools", systemImage: "wrench.and.screwdriver") {}
            }
        }.environment(\.dynamicTypeSize, .large)
        let host = UIHostingController(rootView: page)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        func findList(_ view: UIView) -> UICollectionView? {
            if let list = view as? UICollectionView { return list }
            for child in view.subviews {
                if let list = findList(child) { return list }
            }
            return nil
        }
        for _ in 0..<30 {
            host.view.layoutIfNeeded()
            if findList(host.view)?.visibleCells.count == 4 { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        let list = try #require(findList(host.view))
        list.layoutIfNeeded()
        let frames = list.visibleCells.map(\.frame).sorted { $0.minY < $1.minY }
        try #require(frames.count == 4)
        for frame in frames {
            #expect(abs(frame.height - dp(SettingsListMetrics.minimumRowHeight)) <= 1)
            #expect(abs(frame.minX - dp(SettingsListMetrics.pageInset)) <= 1)
        }
        let gap = frames[3].minY - frames[2].maxY
        #expect(abs(gap - dp(SettingsListMetrics.sectionSpacing)) <= 1)
    }

    @Test func settingsDirectorySummariesMatchPlainRowHeightUnlessUsingAccessibilityText() {
        let sound = "Two-Note Comfort"
        func rowHeight(_ title: String, _ value: String?, size: DynamicTypeSize = .large) -> CGFloat {
            let row = NavRow(title: title, systemImage: "speaker.wave.2", value: value) {}
                .inkBotFormGroup([("Sounds & Haptics", sound), ("Notifications", "On")])
                .environment(\.dynamicTypeSize, size)
            let host = UIHostingController(rootView: row)
            let measured = host.sizeThatFits(in: CGSize(width: 300, height: 2_000))
            #expect(measured.width <= 301)
            return measured.height
        }

        let plain = rowHeight("Models", nil)
        #expect(rowHeight("Notifications", "On") == plain)
        #expect(rowHeight("Sounds & Haptics", sound) == plain)
        #expect(rowHeight("Appearance", String(repeating: "Long ", count: 15)) == plain)
        #expect(rowHeight("Provider", "Line 1\nLine 2") > plain)
        #expect(rowHeight("Provider", "12 models") == plain)
        #expect(rowHeight("Sounds & Haptics", sound, size: .accessibility3)
                > rowHeight("Sounds & Haptics", nil, size: .accessibility3))
    }
    #endif

    @Test func longValuesWrapAndRemainInsideALargeTextPaneInBothDirections() {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let short = height(value: "On", width: 240, size: .accessibility5, direction: direction)
            let long = height(value: "A long provider and model name with a distinct version", width: 240,
                              size: .accessibility5, direction: direction)
            #expect(long > short)
        }
    }

    @Test func onlyDuplicateModelNamesNeedAProviderOrVersion() {
        let names = OpenClawModelsModel.displayNames([
            "a/sonnet": "Sonnet", "b/sonnet": "SONNET", "c/haiku": "Haiku",
            "a/mini-v1": "Mini", "a/mini-v2": "Mini"
        ])
        #expect(names["a/sonnet"] == "Sonnet · a")
        #expect(names["b/sonnet"] == "SONNET · b")
        #expect(names["c/haiku"] == "Haiku")
        #expect(names["a/mini-v1"] == "a/mini-v1")
        #expect(names["a/mini-v2"] == "a/mini-v2")
    }

    private func height(value: String?, width: CGFloat, neighbor: String? = nil,
                        size: DynamicTypeSize = .large, direction: LayoutDirection = .leftToRight) -> CGFloat {
        let row = InkBotFormRow(value: value) { Text("Chat").font(Font.inkBot(.body)) }
            .inkBotFormGroup([("Chat", value), ("Provider", neighbor)])
            .environment(\.dynamicTypeSize, size)
            .environment(\.layoutDirection, direction)
        let host = UIHostingController(rootView: row)
        let measured = host.sizeThatFits(in: CGSize(width: width, height: 2_000))
        #expect(measured.width <= width + 1)
        return measured.height
    }
}
