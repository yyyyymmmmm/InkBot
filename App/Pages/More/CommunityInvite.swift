import Foundation

/// OneDay hosts the public project links. Keep upstream credits separate.
nonisolated enum InkBotLinks {
    static let website = URL(string: "https://oneday.didichou.site")!
    static let support = website.appendingPathComponent("support")
    static let repository = URL(string: "https://github.com/yyyyymmmmm/oneday-app")!
    static let feedback = repository.appendingPathComponent("issues")
    static let hermesAgent = URL(string: "https://github.com/NousResearch/hermes-agent")!
    static let hermesHQ = URL(string: "https://github.com/mrcharlesiv/hermes-hq-app")!
}
