import Foundation

/// InkBot's public project links. Keep upstream credits separate.
nonisolated enum InkBotLinks {
    static let website = URL(string: "https://github.com/yyyyymmmmm/InkBot")!
    static let support = website.appendingPathComponent("issues")
    static let repository = website
    static let feedback = repository.appendingPathComponent("issues")
    static let hermesAgent = URL(string: "https://github.com/NousResearch/hermes-agent")!
    static let hermesHQ = URL(string: "https://github.com/mrcharlesiv/hermes-hq-app")!
}
