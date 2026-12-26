import UIKit

/// The Mac inspector keeps the timeline's symbols and states in its compact, flat list.
final class StepPanelCell: UITableViewCell {
    private let mark = TurnStepGlyph()
    private let text = UILabel()
    private let detail = UILabel()
    private let meta = UILabel()
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        text.font = InspectorLook.textFont
        text.textColor = ChatPalette.label
        text.numberOfLines = 2
        text.lineBreakMode = .byTruncatingTail
        detail.font = InkBotFont.monoFace(ofSize: InspectorLook.detailFont.pointSize)
        detail.textColor = ChatPalette.label2
        detail.lineBreakMode = .byTruncatingMiddle
        meta.font = InspectorLook.detailFont
        meta.textColor = ChatPalette.label2
        for label in [text, detail, meta] { label.adjustsFontForContentSizeCategory = true }
        meta.setContentHuggingPriority(.required, for: .horizontal)
        meta.setContentCompressionResistancePriority(.required, for: .horizontal)
        let words = UIStackView(arrangedSubviews: [text, detail])
        words.axis = .vertical
        words.spacing = dp(2)
        let row = UIStackView(arrangedSubviews: [mark, words, meta])
        row.alignment = .center
        row.spacing = dp(10)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: InkBotFont.symbolSize(16, like: .subheadline, cap: 22)),
            mark.heightAnchor.constraint(equalTo: mark.widthAnchor),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: InspectorLook.margin),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -InspectorLook.margin),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: dp(8)),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -dp(8)),
        ])
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ call: ToolCall) {
        let line = ToolLines.line(call)
        mark.glyph = .step(call)
        mark.tintColor = StepLineCell.tint(call.state, normal: ChatPalette.label2)
        text.text = StepLineCell.words(call, line: line)
        detail.text = StepLineCell.codePreview(line)
        detail.isHidden = detail.text?.isEmpty != false
        meta.text = StepLineCell.status(call)
        meta.textColor = mark.tintColor
        meta.isHidden = meta.text?.isEmpty != false
        accessibilityLabel = [text.text, detail.text, meta.text].compactMap { $0 }.joined(separator: ", ")
        accessibilityTraits = .button
    }
}
