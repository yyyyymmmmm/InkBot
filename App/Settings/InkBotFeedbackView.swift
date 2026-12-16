import SwiftUI
import PhotosUI
import MessageUI

private extension InkBotFeedbackService.Category {
    var title: String {
        switch self {
        case .bug: String(localized: "Usage issue")
        case .feature: String(localized: "Feature request")
        case .connection: String(localized: "Connection issue")
        case .other: String(localized: "Other feedback")
        }
    }

    var prompt: String {
        switch self {
        case .bug: String(localized: "Describe the issue and what led up to it.")
        case .feature: String(localized: "What would you like InkBot to do?")
        case .connection: String(localized: "What happened when you tried to connect?")
        case .other: String(localized: "Tell us what you think.")
        }
    }
}

struct InkBotFeedbackView: View {
    private typealias Service = InkBotFeedbackService
    @StateObject private var service = Service()
    @State private var category = Service.Category.bug
    @State private var message = ""
    @State private var contact = ""
    @State private var selection: [PhotosPickerItem] = []
    @State private var screenshots: [Data] = []
    @State private var diagnostics: String?
    @State private var preview = false
    @State private var log: String?
    @State private var logPreview = false
    @State private var sending = false
    @State private var refreshing = false
    @State private var failure: String?
    @State private var receipt: Service.Record?
    @State private var mail = false
    @State private var copied = false
    @Environment(\.scenePhase) private var scenePhase

    private var text: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var busy: Bool { sending || !selection.isEmpty }
    private var fallbackText: String {
        ["InkBot · " + category.title, text, contact, diagnostics ?? "",
         log == nil ? "" : "[Log attached: \(Service.logAttachmentFilename)]"]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    var body: some View {
        List { Group {
            if let receipt {
                Section {
                    Label("Feedback submitted", systemImage: "checkmark.circle")
                    if let ticket = receipt.ticket { Text(verbatim: ticket).textSelection(.enabled) }
                    Button("Send another") { self.receipt = nil }
                }
            } else {
                Group {
                    details
                    privacy
                }.disabled(busy)
                Section {
                    if let failure {
                        Text(verbatim: failure).foregroundStyle(Color.inkBotLabel2)
                    }
                    Button {
                        sending = true
                        Task { await submit() }
                    } label: {
                        HStack {
                            Text("Submit feedback")
                            if sending { ProgressView() }
                        }.frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .inkBotProminentButtonStyle()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .disabled(busy || text.count < 2)
                    .accessibilityIdentifier("feedback.submit")
                    if failure != nil && !text.isEmpty { fallback.disabled(busy) }
                }
            }
            if !service.records.isEmpty { history }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList()
        .tint(Color.inkBotTint)
        .navigationTitle("Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .task(id: scenePhase) { if scenePhase == .active { await refresh() } }
        .task(id: selection) { await loadScreenshots() }
        .sheet(isPresented: $mail) {
            FeedbackMail(text: fallbackText, images: screenshots, log: log) { result in
                mail = false
                if result == .failed { failure = String(localized: "Email could not be sent.") }
            }
        }
        .alert("Feedback copied", isPresented: $copied) { Button("OK") {} }
    }

    private var details: some View {
        Section {
            Picker(selection: $category) {
                ForEach(Service.Category.allCases, id: \.self) { type in
                    Text(verbatim: type.title).tag(type)
                }
            } label: {
                SettingsRowLabel(title: String(localized: "Feedback type"), systemImage: "tag")
                    .font(Font.inkBot(.body))
            }
            .tint(Color.inkBotLabel2)
            TextField(category.prompt, text: $message, prompt: Text(verbatim: category.prompt).foregroundColor(.inkBotLabel2), axis: .vertical)
                .lineLimit(4...10)
                .padding(.vertical, dp(6))
                .accessibilityLabel("Feedback details")
                .onChange(of: message) { _, value in
                    if value.count > 2000 { message = String(value.prefix(2000)) }
                }
            HStack {
                ForEach(screenshots.indices, id: \.self) { index in
                    if let image = UIImage(data: screenshots[index]) {
                        Button {
                            screenshots.remove(at: index)
                        } label: {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 56, height: 64)
                                .clipShape(.rect(cornerRadius: 8))
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(Color.inkBotLabel, .background)
                                }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove screenshot")
                        .accessibilityValue(String(index + 1))
                    }
                }
                if !selection.isEmpty {
                    ProgressView()
                } else if screenshots.count < 3 {
                    let addLabel = SettingsRowLabel(title: String(localized: "Add screenshots"), systemImage: "photo.badge.plus")
                    PhotosPicker(selection: $selection, maxSelectionCount: 3 - screenshots.count, matching: .images) {
                        addLabel
                    }
                    .foregroundStyle(Color.inkBotLabel)
                }
            }
        } header: {
            InkBotSectionLabel {
                HStack {
                    Text("Feedback details")
                    Spacer()
                    Text(verbatim: "\(message.count) / 2000")
                        .font(Font.inkBot(.footnote)).monospacedDigit()
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var privacy: some View {
        Section {
            HStack(spacing: dp(12)) {
                Image(systemName: "envelope").frame(width: dp(28)).foregroundStyle(Color.inkBotLabel).accessibilityHidden(true)
                TextField("Email or WeChat ID", text: $contact, prompt: Text("Email or WeChat ID").foregroundColor(.inkBotLabel2))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .onChange(of: contact) { _, value in
                        if value.count > 120 { contact = String(value.prefix(120)) }
                    }
            }
            Toggle(isOn: Binding(
                get: { diagnostics != nil },
                set: { diagnostics = $0 ? Service.diagnostics : nil; preview = false }
            )) {
                SettingsRowLabel(title: String(localized: "Include diagnostics"), systemImage: "stethoscope")
            }
            if let diagnostics {
                DisclosureGroup("Preview diagnostics", isExpanded: $preview) {
                    Text(verbatim: diagnostics).font(Font.inkBotMono(.footnote)).textSelection(.enabled)
                }
            }
            Toggle(isOn: Binding(
                get: { log != nil },
                set: { log = $0 ? Service.logAttachmentText() : nil; logPreview = false }
            )) {
                SettingsRowLabel(title: String(localized: "Attach recent log"), systemImage: "doc.text")
            }
            .accessibilityIdentifier("feedback.attachLog")
            if let log {
                DisclosureGroup("Preview log attachment", isExpanded: $logPreview) {
                    VStack(alignment: .leading, spacing: dp(6)) {
                        Text(String(localized: "Attached as \(Service.logAttachmentFilename) (\(Self.size(log))). Secrets and addresses are removed."))
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                        Text(verbatim: String(log.suffix(6000)))
                            .font(Font.inkBotMono(.footnote)).textSelection(.enabled)
                    }
                }
            }
        } header: {
            InkBotSectionLabel { Text("Additional information (optional)") }
        } footer: {
            InkBotSectionFooter {
                Text("Feedback may be forwarded to third-party services. Remove sensitive information from your message and screenshots.")
            }
        }
    }

    @ViewBuilder private var fallback: some View {
        if !Service.email.isEmpty && MFMailComposeViewController.canSendMail() {
            Button("Send by email") { mail = true }
        }
        Button("Copy feedback text") {
            UIPasteboard.general.string = fallbackText
            copied = true
        }
    }

    private var history: some View {
        Section {
            ForEach(service.records) { record in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(verbatim: record.category.title)
                        Spacer()
                        Text(verbatim: status(record.status)).foregroundStyle(Color.inkBotLabel2)
                    }
                    Text(verbatim: [record.date.formatted(date: .abbreviated, time: .shortened), record.ticket]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).textSelection(.enabled)
                    if !record.replies.isEmpty {
                        DisclosureGroup("Developer reply") {
                            ForEach(Array(record.replies.enumerated()), id: \.offset) { _, reply in
                                Text(verbatim: reply).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        } header: { InkBotSectionLabel { Text("Recent submissions") } }
    }

    private static func size(_ text: String) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(text.utf8.count), countStyle: .file)
    }

    private func status(_ raw: String) -> String {
        switch raw {
        case "received": String(localized: "Received")
        case "fixed": String(localized: "Fixed")
        case "closed": String(localized: "Closed")
        default: String(localized: "Awaiting confirmation")
        }
    }

    private func refresh() async {
        guard !sending, !refreshing, !service.records.isEmpty else { return }
        refreshing = true
        defer { refreshing = false }
        await service.refresh()
    }

    private func submit() async {
        defer { sending = false }
        failure = nil
        do {
            receipt = try await service.submit(category: category, message: text, contact: contact,
                                               screenshots: screenshots, diagnostics: diagnostics, log: log)
            message = ""
            contact = ""
            screenshots = []
            diagnostics = nil
            preview = false
            log = nil
            logPreview = false
        } catch {
            failure = error.localizedDescription
        }
    }

    private func loadScreenshots() async {
        guard !selection.isEmpty else { return }
        var loaded: [Data] = []
        for item in selection {
            let data = try? await item.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            if let data, let jpeg = await Self.compress(data) {
                loaded.append(jpeg)
            } else {
                failure = String(localized: "Couldn’t load one or more screenshots. Try smaller images.")
            }
        }
        guard !Task.isCancelled else { return }
        screenshots.append(contentsOf: loaded)
        selection = []
    }

    // Decode only a thumbnail, apply the source orientation and omit source metadata.
    @concurrent private static func compress(_ data: Data) async -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        for size in [1920, 1280, 960] {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: size]
            if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
               let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.8), jpeg.count <= 550_000 {
                return jpeg
            }
        }
        return nil
    }
}

private struct FeedbackMail: UIViewControllerRepresentable {
    let text: String
    let images: [Data]
    let log: String?
    let finish: (MFMailComposeResult) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let composer = MFMailComposeViewController()
        composer.mailComposeDelegate = context.coordinator
        composer.setToRecipients([InkBotFeedbackService.email])
        composer.setSubject("InkBot · " + String(localized: "Feedback"))
        composer.setMessageBody(text, isHTML: false)
        for (index, jpeg) in images.enumerated() {
            composer.addAttachmentData(jpeg, mimeType: "image/jpeg", fileName: "screenshot-\(index + 1).jpg")
        }
        if let log {
            composer.addAttachmentData(Data(log.utf8), mimeType: "text/plain",
                                       fileName: InkBotFeedbackService.logAttachmentFilename)
        }
        return composer
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let finish: (MFMailComposeResult) -> Void
        init(finish: @escaping (MFMailComposeResult) -> Void) { self.finish = finish }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            finish(result)
        }
    }
}
