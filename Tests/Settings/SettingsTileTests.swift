import Testing
import UIKit
@testable import InkBot

@MainActor @Suite struct SettingsTileTests {
    @Test func settingsListColumnsMatchSearch() {
        let iconLeading = SettingsListMetrics.pageInset + SettingsListMetrics.rowInset
        #expect(SettingsListMetrics.pageInset == 16)
        #expect(iconLeading == 32)
        #expect(SettingsListMetrics.iconSlot == 24)
        #expect(iconLeading + SettingsListMetrics.iconSlot + SettingsListMetrics.iconGap == 68)
        #expect(SettingsListMetrics.minimumRowHeight == 56)
        #expect(SettingsListMetrics.sectionSpacing == 12)
        #expect(SettingsListMetrics.minimumRowHeight - 2 * SettingsListMetrics.verticalInset == 44)
    }

    @Test func everySettingsSymbolHasAValidOutlineInBothModes() {
        let symbols = [
            "circle.lefthalf.filled", "paintpalette", "paintbrush", "desktopcomputer", "circle.righthalf.filled",
            "textformat.size", "bubble.left.and.bubble.right", "rectangle.compress.vertical", "circle.dashed", "rectangle.topthird.inset.filled",
            "dock.rectangle", "sidebar.left", "app.badge", "bell.badge", "hand.raised",
            "clock.arrow.circlepath", "person.crop.circle", "location", "checklist", "calendar",
            "alarm", "photo.on.rectangle", "heart", "figure.walk.motion", "music.note",
            "square.and.pencil", "phone", "envelope", "gift", "mappin.and.ellipse",
            "building.2", "house", "scope", "lock", "eye",
            "calendar.badge.plus", "magnifyingglass", "paperplane", "figure.walk", "bed.double",
            "figure.run", "waveform.path.ecg", "music.note.list", "playpause", "message",
            "flame", "figure", "drop", "ear", "brain.head.profile",
            "figure.stairs", "carrot", "lungs", "list.bullet.clipboard", "waveform.path.ecg.rectangle",
            "plus.square", "wrench.and.screwdriver", "clock", "paperclip", "arrow.counterclockwise",
            "lightbulb", "hand.wave", "folder", "folder.badge.plus", "face.smiling",
            "doc.badge.ellipsis", "capsule", "safari", "text.line.last.and.arrowtriangle.forward", "command",
            "star", "star.slash", "speaker.wave.2", "hand.tap", "gauge.with.dots.needle.67percent",
            "cube", "viewfinder", "arrow.turn.down.right", "cpu", "rectangle.3.group",
            "bubble.left.and.text.bubble.right", "questionmark.bubble", "minus.circle", "bubble.left", "photo",
            "terminal", "doc.text", "lock.shield", "checkmark.shield", "archivebox",
            "globe", "network", "brain", "mic", "waveform",
            "gearshape.2", "timer", "wrench", "doc.plaintext", "person.crop.rectangle.stack",
            "person.badge.key", "folder.badge.gearshape", "bolt", "key", "creditcard",
            "cloud", "sparkles", "sun.horizon", "sun.max", "rectangle.stack",
            "moon", "sunrise", "doc.text.magnifyingglass", "slider.horizontal.3", "checkmark.circle",
            "pause.circle", "point.3.connected.trianglepath.dotted", "powerplug", "rectangle.split.3x1", "square.and.arrow.up",
            "info.circle", "puzzlepiece.extension", "arrow.triangle.2.circlepath", "arrow.down.circle", "square.grid.2x2",
            "hammer",
        ]
        for dark in [true, false] {
            for symbol in symbols {
                let outline = SettingsRowLabel.outline(symbol, dark: dark)
                #expect(UIImage(systemName: outline) != nil, "\(symbol) → \(outline)")
            }
        }
        #expect(SettingsRowLabel.outline("face.smiling", dark: true) == "face.smiling.inverse")
        #expect(SettingsRowLabel.outline("bubble.left.fill", dark: false) == "bubble.left")
    }

    @Test func everyGatewayPageAndDeviceAccessRowHasItsSymbol() {
        let sections = ConfigCatalog.sections + [VoiceSettingsCatalog.section]
        var symbols = sections.flatMap { [$0.symbol] + $0.pages.map(\.symbol) }
        for kind in DeviceAccess.Kind.allCases { symbols += [kind.systemImage] + kind.scopes.map(\.systemImage) }
        for symbol in Set(symbols) { #expect(UIImage(systemName: SettingsRowLabel.outline(symbol, dark: false)) != nil, "\(symbol)") }
    }
}
