import SwiftUI

/// The parent and the disclosure footer are collection items, not controls nested in chat rows.
/// That keeps the full row tappable and reserves the chat's swipe and long press for the child.
struct SessionAgentParent: View {
    let profile: String
    let name: String
    let head: JSONValue?
    let time: String
    let total: Int
    let unread: Int
    let open: Bool

    var body: some View {
        HStack(spacing: 10) {
            HeadImage(raw: head, profile: profile, size: 36)
            Text(name)
                .font(Font.inkBot(.body, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel)
                .lineLimit(1)
            Image(systemName: open ? "chevron.down" : "chevron.forward")
                .font(Font.inkBot(.caption2, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel2)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: InkBotSpace.s2) {
                Text(time).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                if let count = ConversationUnreadBadge.label(unread: unread > 0, count: unread) {
                    Text(count)
                        .font(Font.inkBot(.caption2, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, InkBotSpace.s4)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Color.inkBotRed, in: Capsule())
                }
            }.fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name, SessionHeaderFold.countWords(total: total, unread: 0), time,
                             unread > 0 ? String(localized: "Unread messages: \(String(unread))") : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .accessibilityAddTraits(.isButton)
    }
}

/// A fixed leading slot keeps both title origins identical when a child is read.
private struct AgentBranch: View {
    let last: Bool
    let unread: Bool
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        GeometryReader { geometry in
            let middle = geometry.size.height / 2
            Path { line in
                line.move(to: CGPoint(x: 34, y: 0))
                line.addLine(to: CGPoint(x: 34, y: middle - 8))
                line.addQuadCurve(to: CGPoint(x: 42, y: middle), control: CGPoint(x: 34, y: middle))
                line.addLine(to: CGPoint(x: unread ? 46 : 55, y: middle))
                if !last {
                    line.move(to: CGPoint(x: 34, y: middle - 8))
                    line.addLine(to: CGPoint(x: 34, y: geometry.size.height))
                }
            }
            .stroke(Color.inkBotLabel2.opacity(0.40), lineWidth: 1)
            if unread {
                Circle().fill(Color.inkBotRed).frame(width: 7, height: 7).position(x: 53, y: middle)
            }
        }
        .frame(width: 62)
        .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
        .accessibilityHidden(true)
    }
}

struct SessionAgentChild: View {
    let session: SessionSummary
    let time: String
    let project: String?
    let last: Bool
    let work: ListWork?
    let busy: Bool
    let runStartedAt: Date?
    @Environment(\.dynamicTypeSize) private var size

    private var title: String {
        let draft = session.pending == nil ? "" : String(localized: "[Draft]") + " "
        return draft + (project.map { $0 + " · " } ?? "") + SessionRowView.phoneTitle(session)
    }

    private var spoken: String {
        let unread = String(max(1, session.unreadMessageCount ?? 1))
        return [title, session.pinned ? String(localized: "Pinned") : nil, work?.label,
                session.unread ? String(localized: "Unread messages: \(unread)") : nil,
                work == .running ? nil : time].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(Font.inkBot(.callout, weight: session.unread ? .semibold : .regular))
                .foregroundStyle(Color.inkBotLabel)
                .lineLimit(size.isAccessibilitySize ? 2 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if session.pinned { Image(systemName: "pin.fill").font(Font.inkBot(.caption2)).foregroundStyle(Color.inkBotLabel2) }
            if busy {
                ProgressView().controlSize(.small)
            } else if work == .running {
                SessionRunClock(startedAt: runStartedAt).id(SessionListPipeline.key(session))
            } else {
                if let work { ListWorkMark(state: work) }
                Text(time).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).fixedSize()
            }
        }
        .padding(.leading, 62)
        .padding(.trailing, 16)
        .frame(minHeight: 44)
        .background(alignment: .leading) { AgentBranch(last: last, unread: session.unread) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
    }
}

struct SessionAgentMore: View {
    let more: Int

    var body: some View {
        Text(more > 0 ? String(localized: "Show \(more) More") : String(localized: "Show Less"))
            .font(Font.inkBot(.subheadline, weight: .medium))
            .foregroundStyle(Color.inkBotTint)
            .padding(.leading, 62)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(alignment: .leading) { AgentBranch(last: true, unread: false) }
            .contentShape(Rectangle())
            .accessibilityLabel(SessionRowWords.showMoreLabel(more))
            .accessibilityAddTraits(.isButton)
    }
}
