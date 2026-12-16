import Observation
import SwiftUI
import UIKit

/// The Feather Trail icon stays first. Each alternate has its own silhouette.
/// The 504 px previews are independent of the appearance selected for chat.
nonisolated struct AppIconChoice: Identifiable, Hashable, Sendable {
    let themeID: String
    let displayName: String
    let id: String
    let thumbnail: String

    private init(_ themeID: String, _ displayName: String) {
        self.themeID = themeID
        self.displayName = displayName
        let suffix = themeID.prefix(1).uppercased() + themeID.dropFirst()
        id = themeID == "featherTrail" ? Self.primary : "AppIcon-" + suffix
        thumbnail = themeID == "featherTrail" ? "IconThumb-Default" : "IconThumb-" + suffix
    }

    static let primary = "AppIcon"
    static let inkBot = AppIconChoice("featherTrail", String(localized: "Feather Trail"))
    static let all: [AppIconChoice] = [
        inkBot,
        .init("inkDot", String(localized: "Ink Dot")),
        .init("wingBot", String(localized: "Wing Bot")),
        .init("glow", String(localized: "Glow")),
        .init("inkSwift", String(localized: "Ink Swift")),
        .init("starMatrix", String(localized: "Star Matrix")),
        .init("pixelBird", String(localized: "Pixel Bird")),
        .init("paperKite", String(localized: "Paper Kite")),
        .init("chatWing", String(localized: "Chat Wing")),
        .init("blueSwift", String(localized: "Blue Swift")),
        .init("penNib", String(localized: "Pen Nib")),
        .init("tides", String(localized: "Tides")),
        .init("letter", String(localized: "Letter")),
        .init("orbit", String(localized: "Orbit")),
        .init("nightFlight", String(localized: "Night Flight"))
    ]

    var title: String { id == Self.primary ? "InkBot" : displayName }
    var alternateName: String? { id == Self.primary ? nil : id }
    var preview: String { id == Self.primary ? "AppIcon-Preview" : thumbnail }

    // Retired palette IDs show the primary preview until the user explicitly confirms a new icon.
    static func choice(named name: String?) -> Self {
        all.first { $0.alternateName == name } ?? inkBot
    }

    // Catalyst still calls these helpers to render the Dock icon with the system appearance.
    static func worn(named name: String?) -> (choice: Self, look: AppIconLook) {
        (choice(named: name), .automatic)
    }
    func alternateName(_ look: AppIconLook) -> String? { alternateName }
}

nonisolated enum AppIconLook: Sendable {
    case automatic, light, dark
    func isDark(onDark dark: Bool) -> Bool {
        switch self {
        case .automatic: dark
        case .light: false
        case .dark: true
        }
    }
}

/// The system may report its previous alternateIconName just after an update.
/// Keep the confirmed selection for this process, and serialize changes across windows.
@MainActor @Observable final class InkBotIconSelection {
    static let shared = InkBotIconSelection()
    private(set) var installed: String?
    private(set) var applying = false

    private init() {
        #if targetEnvironment(macCatalyst)
        installed = MacDockIcon.chosen
        #else
        installed = UIApplication.shared.alternateIconName
        #endif
    }

    func apply(_ choice: AppIconChoice) async throws {
        guard AppIcons.canChange, !applying, choice.alternateName != installed else { return }
        applying = true
        defer { applying = false }
        #if targetEnvironment(macCatalyst)
        MacDockIcon.chosen = choice.alternateName
        MacDockIcon.apply()
        #else
        try await UIApplication.shared.setAlternateIconName(choice.alternateName)
        #endif
        installed = choice.alternateName
        NotificationCenter.default.post(name: AppIcons.changed, object: nil)
    }
}

@MainActor enum AppIcons {
    static let changed = Notification.Name("InkBotAppIconChanged")
    static var canChange: Bool {
        #if targetEnvironment(macCatalyst)
        true
        #else
        UIApplication.shared.supportsAlternateIcons
        #endif
    }
    static var current: AppIconChoice { AppIconChoice.choice(named: InkBotIconSelection.shared.installed) }
    static var wornTitle: String { current.displayName }

    static func picture(_ choice: AppIconChoice, dark: Bool, pixels: Int) -> UIImage? {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        return UIImage(named: choice.preview, in: nil, compatibleWith: traits)
    }

    static func wornPicture(dark: Bool, pixels: Int) -> UIImage? {
        picture(current, dark: dark, pixels: pixels)
    }

    /// Refresh the system's cached launch picture once per update.
    static func dropStaleLaunchPicture() {
        #if !targetEnvironment(macCatalyst)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let key = "InkBotLaunchPictureDroppedBuild"
        guard UserDefaults.standard.string(forKey: key) != build else { return }
        UserDefaults.standard.set(build, forKey: key)
        let splash = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/SplashBoard")
        guard FileManager.default.fileExists(atPath: splash.path) else { return }
        do {
            try FileManager.default.removeItem(at: splash)
            AppLog.note("settings", "launch picture dropped (build \(build))")
        } catch {
            AppLog.note("settings", "launch picture kept: \(error.localizedDescription)")
        }
        #endif
    }
}

struct InkBotAppMark: View {
    let side: CGFloat
    var body: some View {
        AppIconPreview(choice: .inkBot, side: side)
            .accessibilityHidden(true)
    }
}

struct WornAppIcon: View {
    let side: CGFloat
    var body: some View {
        AppIconPreview(choice: AppIcons.current, side: side)
            .accessibilityHidden(true)
    }
}

private struct AppIconPreview: View {
    let choice: AppIconChoice
    let side: CGFloat
    var body: some View {
        let mask = RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
        Image(choice.preview)
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .frame(width: side, height: side)
            .clipShape(mask)
            .overlay(mask.strokeBorder(Color.inkBotStroke, lineWidth: InkBotShape.line(0.5)))
    }
}
