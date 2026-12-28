import SwiftUI
import UIKit

/// Editing never changes the saved value until a valid, available combination is accepted.
struct DictationShortcutEditor {
    var value: DictationShortcut?
    private(set) var recording = false
    private(set) var message: String?

    mutating func begin() { recording = true; message = nil }
    mutating func cancel() { recording = false; message = nil }
    mutating func turnOff() { value = nil; cancel() }
    mutating func restoreDefault() { value = .defaultValue; cancel() }
    mutating func accept(_ input: String, flags: UIKeyModifierFlags) -> Bool {
        guard recording else { return false }
        guard let candidate = DictationShortcut(input: input, modifiers: flags) else {
            message = String(localized: "Include Command, Control or Option with a letter, number or symbol.")
            return false
        }
        if let conflict = candidate.conflict {
            message = String(localized: "Already used for \(conflict). Choose another shortcut.")
            return false
        }
        value = candidate
        cancel()
        return true
    }
}

/// The directory only reflects saved changes. The recorder lives in the pushed page.
struct DictationShortcutRow: View {
    let router: SettingsRouter
    @State private var value = DictationShortcutPref.read()

    var body: some View {
        ValueRow(title: String(localized: "Dictation Shortcut"),
                 value: value?.display ?? String(localized: "Off"), systemImage: "keyboard") {
            VoiceSettingsScreens.openDictationShortcut(router: router)
        }
        .accessibilityIdentifier("settings.dictation-shortcut.row")
        .onAppear { value = DictationShortcutPref.read() }
        .onReceive(NotificationCenter.default.publisher(for: DictationShortcutPref.didChange)) { _ in
            value = DictationShortcutPref.read()
        }
    }
}

struct DictationShortcutPage: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editor = DictationShortcutEditor(value: DictationShortcutPref.read())

    var body: some View {
        InkBotSettingsList {
            Section {
                if editor.recording {
                    ShortcutRecorder(value: editor.value?.display ?? String(localized: "Off"), recording: Binding(
                        get: { editor.recording }, set: { if !$0 { editor.cancel() } }
                    )) { input, flags in
                        let accepted = editor.accept(input, flags: flags)
                        if accepted { persist() }
                        return accepted
                    }
                    .frame(minHeight: DeviceWord.isMac && !typeSize.isAccessibilitySize ? MacForm.controlHeight : dp(44))
                    .accessibilityIdentifier("settings.dictation-shortcut")
                    Button("Cancel", role: .cancel) { editor.cancel() }
                        .accessibilityIdentifier("settings.dictation-shortcut.cancel")
                } else {
                    Button {
                        editor.begin()
                    } label: {
                        SettingsRowLabel(title: String(localized: "Edit shortcut"), systemImage: "keyboard",
                                         value: editor.value?.display ?? String(localized: "Off"))
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("settings.dictation-shortcut.edit")
                }
            } footer: {
                if let message = editor.message {
                    InkBotSectionFooter { Text(message).foregroundStyle(Color.inkBotRed) }
                }
            }
            if !editor.recording {
                Section {
                    if editor.value != .defaultValue {
                        Button("Restore Default (⇧⌘D)") { editor.restoreDefault(); persist() }
                            .accessibilityIdentifier("settings.dictation-shortcut.default")
                    }
                    if editor.value != nil {
                        Button("Turn off shortcut", role: .destructive) { editor.turnOff(); persist() }
                            .accessibilityIdentifier("settings.dictation-shortcut.off")
                    }
                }
            }
        }
        .accessibilityIdentifier("settings.dictation-shortcut.page")
        .onDisappear { editor.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: DictationShortcutPref.didChange)) { _ in
            editor.value = DictationShortcutPref.read()
        }
    }

    private func persist() { DictationShortcutPref.write(editor.value) }
}

/// The Mac Chat settings pane keeps its inline hardware keyboard recorder.
struct DictationShortcutSection: View {
    @State private var editor = DictationShortcutEditor(value: DictationShortcutPref.read())

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: dp(10)) {
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: String(localized: "Dictate with Hermes"), systemImage: "mic",
                        subtitle: String(localized: "Start and stop dictation."))
                    Spacer(minLength: 12)
                    HStack(spacing: dp(8)) {
                        if editor.recording {
                            ShortcutRecorder(value: editor.value?.display ?? String(localized: "Off"), recording: Binding(
                                get: { editor.recording }, set: { if !$0 { editor.cancel() } }
                            )) { input, flags in
                                let accepted = editor.accept(input, flags: flags)
                                if accepted { persist() }
                                return accepted
                            }
                            .frame(width: DeviceWord.isMac ? MacForm.fixed(150) : 150,
                                   height: DeviceWord.isMac ? MacForm.controlHeight : 36)
                            .accessibilityIdentifier("settings.dictation-shortcut")
                            Button("Cancel") { editor.cancel() }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.inkBotLabel2)
                                .accessibilityIdentifier("settings.dictation-shortcut.cancel")
                        } else {
                            if let value = editor.value {
                                Text(value.display)
                                    .font(Font.inkBot(.body))
                                    .padding(.horizontal, dp(10))
                                    .padding(.vertical, dp(4))
                                    .background(Color.inkBotLabel3.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                                    .accessibilityLabel("Dictation shortcut")
                                    .accessibilityValue(value.display)
                                    .accessibilityIdentifier("settings.dictation-shortcut")
                            } else {
                                Text("Off").foregroundStyle(Color.inkBotLabel2)
                                    .accessibilityIdentifier("settings.dictation-shortcut")
                            }
                            ShortcutIconButton(symbol: "pencil", label: String(localized: "Edit shortcut"),
                                               identifier: "settings.dictation-shortcut.edit") { editor.begin() }
                            if editor.value != nil {
                                ShortcutIconButton(symbol: "trash", label: String(localized: "Turn off shortcut"),
                                                   identifier: "settings.dictation-shortcut.off") {
                                    editor.turnOff(); persist()
                                }
                            }
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .buttonStyle(.borderless)
                }
                if let message = editor.message {
                    Text(message)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotRed)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, dp(4))
            .inkBotMacFormRowHeight()
            .contentShape(Rectangle())
            .contextMenu {
                Button("Restore Default (⇧⌘D)") { editor.restoreDefault(); persist() }
                    .accessibilityIdentifier("settings.dictation-shortcut.default")
            }
        } header: { InkBotSectionLabel { Text("Keyboard Shortcuts") } }
        .onReceive(NotificationCenter.default.publisher(for: DictationShortcutPref.didChange)) { _ in
            editor.value = DictationShortcutPref.read()
        }
    }

    private func persist() { DictationShortcutPref.write(editor.value) }
}

/// Explicit house surface registration also covers controls inserted after the page's pointer scan.
private struct ShortcutIconButton: UIViewRepresentable {
    let symbol: String
    let label: String
    let identifier: String
    let action: () -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system).inkBotPad()
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15)
        configuration.contentInsets = .init(top: 6, leading: 6, bottom: 6, trailing: 6)
        button.configuration = configuration
        PointerEffects.surface(button, radius: 6)
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        button.tintColor = InkBotPalette.label2
        button.accessibilityLabel = label
        button.accessibilityIdentifier = identifier
        button.removeAction(identifiedBy: .init("shortcut.action"), for: .touchUpInside)
        button.addAction(UIAction(identifier: .init("shortcut.action")) { _ in action() }, for: .touchUpInside)
    }
}

private struct ShortcutRecorder: UIViewRepresentable {
    var value: String
    @Binding var recording: Bool
    var accept: (String, UIKeyModifierFlags) -> Bool

    func makeUIView(context: Context) -> ShortcutRecorderControl { ShortcutRecorderControl() }
    func updateUIView(_ view: ShortcutRecorderControl, context: Context) {
        view.changed = { recording = $0 }
        view.accept = accept
        view.setRecording(recording, value: value)
    }
}

final class ShortcutRecorderControl: UIControl {
    private let label = UILabel()
    var changed: ((Bool) -> Void)?
    var accept: ((String, UIKeyModifierFlags) -> Bool)?
    private var recording = false
    private var value = String(localized: "Off")

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 6
        layer.borderWidth = 1
        addSubview(label)
        label.textAlignment = .center
        label.adjustsFontForContentSizeCategory = true
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Dictation shortcut")
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override var canBecomeFirstResponder: Bool { true }
    override func layoutSubviews() { super.layoutSubviews(); label.frame = bounds.insetBy(dx: 6, dy: 0) }

    func setRecording(_ on: Bool, value: String) {
        self.value = value
        recording = on
        label.font = InkBotFont.preferred(.body)
        label.text = on ? String(localized: "Press shortcut") : value
        label.textColor = on ? InkBotPalette.label2 : InkBotPalette.label
        backgroundColor = InkBotPalette.card
        layer.borderColor = (on ? tintColor : InkBotPalette.label3).cgColor
        accessibilityValue = on ? String(localized: "Recording. Press a key combination. Escape cancels.") : value
        if on && !isFirstResponder { becomeFirstResponder() }
        if !on && isFirstResponder { resignFirstResponder() }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if recording && window != nil && !isFirstResponder { becomeFirstResponder() }
    }
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result && recording { recording = false; changed?(false) }
        return result
    }

    // Reserve existing menu keys locally while recording so they can be rejected without running the action.
    override var keyCommands: [UIKeyCommand]? {
        guard recording else { return nil }
        let keys = KeyCommands.tableCommands().map(\.command) + KeyCommands.alternates
        return keys.compactMap { key in
            guard let input = key.input else { return nil }
            let command = UIKeyCommand(action: #selector(recordCommand(_:)), input: input, modifierFlags: key.modifierFlags)
            command.wantsPriorityOverSystemBehavior = true
            command.repeatBehavior = .nonRepeatable
            return command
        }
    }
    @objc private func recordCommand(_ command: UIKeyCommand) {
        guard let input = command.input else { return }
        record(input, flags: command.modifierFlags)
    }
    private func record(_ input: String, flags: UIKeyModifierFlags) {
        if input == UIKeyCommand.inputEscape { changed?(false); setRecording(false, value: value); return }
        if accept?(input, flags) == true { changed?(false); setRecording(false, value: value) }
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard recording else { super.pressesBegan(presses, with: event); return }
        for press in presses {
            guard let key = press.key, !key.charactersIgnoringModifiers.isEmpty else { continue }
            record(key.charactersIgnoringModifiers, flags: key.modifierFlags)
        }
    }
}
