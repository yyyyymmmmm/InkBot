// Gateway QR capture and local image import. Each engine accepts its own setup format.

import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
#if !targetEnvironment(macCatalyst)
import VisionKit
#endif

nonisolated enum GatewayQRMode: String, Identifiable, Sendable {
    case hermes, openclaw

    var id: String { rawValue }

    enum Scan: Sendable, Equatable {
        case address(String), setup(OpenClawSetupLink), invalid(String)
    }

    func decodeImage(_ data: Data) -> Scan {
        switch OpenClawSetupCode.imagePayloads(data) {
        case .failure(let error): return .invalid(error.userMessage)
        case .success(let payloads): return parse(payloads)
        }
    }

    func parse(_ payloads: [String]) -> Scan {
        switch self {
        case .openclaw:
            switch OpenClawSetupCode.parsePayloads(payloads) {
            case .success(let link): return .setup(link)
            case .failure(let error): return .invalid(error.userMessage)
            }
        case .hermes:
            // Allow just the setup link, never a generic website, multiple targets, or a login payload.
            guard payloads.count == 1, let payload = payloads.first, payload.utf8.count <= 1024,
                  let url = URL(string: payload, encodingInvalidCharacters: false),
                  url.user == nil, url.password == nil, url.fragment == nil, url.port == nil, url.path.isEmpty,
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  items.count == 1, let raw = items.first?.value,
                  case .connect(let address)? = NotificationRules.link(url, scheme: AppIdentity.current.urlScheme),
                  raw.lowercased() == address || raw.lowercased() == address + "/",
                  let target = try? GatewayAddress.validated(address),
                  (1...65535).contains(target.port ?? 443),
                  let host = target.host, host.utf8.count <= 253,
                  host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy(Self.validLabel) else {
                return .invalid(String(localized: "Scan a single Hermes setup QR code with an HTTPS server address."))
            }
            return .address(target.absoluteString)
        }
    }

    private static func validLabel(_ label: Substring) -> Bool {
        (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
        label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
    }
}

struct GatewayQRScannerSheet: View {
    private enum QRImage: Equatable {
        case photo(PhotosPickerItem)
        case file(URL)
    }

    private enum Availability: Equatable {
        case checking
        case ready
        case review(String)
        case cameraDenied
        case cameraRestricted
        case unavailable(String)
    }

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    let mode: GatewayQRMode
    let onAddress: (String) -> Void
    let onSetupLink: (OpenClawSetupLink) -> Void
    let onPasteCode: () -> Void
    let onDismiss: () -> Void

    @State private var availability: Availability = .checking
    @State private var torchEnabled = false
    @State private var scanError: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var choosingFile = false
    @State private var qrImage: QRImage?
    @State private var finished = false
    private var isDecodingPhoto: Bool { qrImage != nil }

    private var hermes: Bool { mode == .hermes }
    private var hermesImportHint: String {
        String(localized: "Choose an image of the Hermes setup QR code, or enter the server address manually.")
    }
    private var scannerTitle: String {
        if hermes { return String(localized: "Hermes Setup") }
        return DeviceWord.isMac ? String(localized: "OpenClaw Setup") : String(localized: "Scan OpenClaw QR")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                switch availability {
                case .checking:
                    VStack(spacing: dp(12)) {
                        ProgressView()
                        Text(DeviceWord.isMac ? String(localized: "Preparing importer…") : String(localized: "Preparing camera…"))
                            .font(Font.inkBot(.subheadline))
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.inkBotPage.ignoresSafeArea())

                case .review(let address):
                    reviewAddress(address)
                case .ready:
                    #if !targetEnvironment(macCatalyst)
                    liveScannerContent
                    #else
                    fallbackView(
                        symbol: "qrcode.viewfinder",
                        tint: Color.inkBotLabel2,
                        title: String(localized: "Choose a QR Image"),
                        message: hermes ? hermesImportHint : String(localized: "Select a screenshot of your /pair qr or openclaw qr code from Photos, or paste the setup code instead."),
                        showOpenSettings: false,
                        showRetry: false
                    )
                    #endif

                case .cameraDenied:
                    fallbackView(
                        symbol: "camera.fill",
                        tint: Color.inkBotOrange,
                        title: String(localized: "Camera Access Needed"),
                        message: hermes ? hermesImportHint : String(localized: "Allow camera access in Settings to scan your /pair qr code, or choose a QR screenshot from Photos or paste the setup code below."),
                        showOpenSettings: true,
                        showRetry: false
                    )

                case .cameraRestricted:
                    fallbackView(
                        symbol: "lock.shield.fill",
                        tint: Color.inkBotRed,
                        title: String(localized: "Camera Restricted"),
                        message: hermes ? hermesImportHint : String(localized: "Camera access is restricted on this device. Choose a QR screenshot from Photos or paste a setup code instead."),
                        showOpenSettings: false,
                        showRetry: false
                    )

                case .unavailable(let reason):
                    fallbackView(
                        symbol: "qrcode.viewfinder",
                        tint: Color.inkBotLabel2,
                        title: DeviceWord.isMac ? String(localized: "Import QR Image") : String(localized: "Camera Scanner Unavailable"),
                        message: hermes ? hermesImportHint : reason,
                        showOpenSettings: false,
                        showRetry: Self.cameraScannerSupported
                    )
                }
            }
            .navigationTitle(scannerTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { finish(onDismiss) }
                        .accessibilityIdentifier("\(mode.rawValue)-qr-cancel")
                }
                if availability == .ready {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { choosingFile = true } label: {
                            Label("Choose QR Image from Files", systemImage: "folder")
                        }
                        .disabled(isDecodingPhoto)
                        .accessibilityIdentifier("\(mode.rawValue)-qr-file-toolbar")
                    }
                }
            }
        }
        .task { await evaluateAvailability(requestPermissionIfNeeded: true) }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await evaluateAvailability(requestPermissionIfNeeded: false) }
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            selectedPhoto = nil
            qrImage = .photo(item)
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url): qrImage = .file(url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    showScanError(OpenClawSetupCodeError.unreadableImage.userMessage)
                }
            }
        }
        .task(id: qrImage) {
            guard let qrImage, !finished else { return }
            await decode(qrImage)
        }
        .onDisappear {
            torchEnabled = false
        }
    }

    #if !targetEnvironment(macCatalyst)
    private var liveScannerContent: some View {
        ZStack {
            GatewayDataScannerRepresentable(
                torchEnabled: $torchEnabled,
                mode: mode,
                onScan: receive,
                onUnavailable: { reason in
                    if case .review = availability { return }
                    torchEnabled = false
                    availability = .unavailable(reason)
                }
            )
            .ignoresSafeArea()

            VStack(spacing: dp(16)) {
                RoundedRectangle(cornerRadius: dp(24), style: .continuous)
                    .strokeBorder(Color.white.opacity(0.92), lineWidth: 3)
                    .background(
                        RoundedRectangle(cornerRadius: dp(24), style: .continuous)
                            .fill(Color.white.opacity(0.04))
                    )
                    .frame(width: 240, height: 240)
                    .accessibilityHidden(true)

                Text(hermes ? String(localized: "Point at the Hermes setup QR code") : String(localized: "Point at /pair qr or openclaw qr"))
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, dp(14))
                    .padding(.vertical, dp(8))
                    .background(Color.black.opacity(0.68), in: Capsule())
            }
            .allowsHitTesting(false)

            VStack {
                if let scanError {
                    HStack(spacing: dp(10)) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.inkBotOrange)
                            .accessibilityHidden(true)
                        Text(scanError)
                            .font(Font.inkBot(.footnote, weight: .medium))
                            .foregroundStyle(Color.white)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, dp(14))
                    .padding(.vertical, dp(10))
                    .background(Color.black.opacity(0.80), in: RoundedRectangle(cornerRadius: dp(14), style: .continuous))
                    .padding(.top, dp(16))
                    .padding(.horizontal, dp(20))
                    .accessibilityElement(children: .combine)
                    .transition(.inkBotMotion(.move(edge: .top).combined(with: .opacity)))
                }

                Spacer()

                HStack(spacing: dp(12)) {
                    if Self.deviceHasTorch {
                        Button {
                            torchEnabled.toggle()
                            Haptics.play(.selection)
                        } label: {
                            Label(
                                torchEnabled ? String(localized: "Flash On") : String(localized: "Flash"),
                                systemImage: torchEnabled ? "flashlight.on.fill" : "flashlight.off.fill"
                            )
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .foregroundStyle(torchEnabled ? Color.black : Color.white)
                            .padding(.horizontal, dp(14))
                            .padding(.vertical, dp(10))
                            .frame(minWidth: 44, minHeight: 44)
                            .background(torchEnabled ? Color.inkBotOrange : Color.black.opacity(0.68), in: Capsule())
                        }
                        .accessibilityLabel(torchEnabled ? String(localized: "Turn off flashlight") : String(localized: "Turn on flashlight"))
                    }

                    let readingPhoto = isDecodingPhoto
                    let photoSpacing = dp(6)
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        HStack(spacing: photoSpacing) {
                            if readingPhoto {
                                ProgressView().tint(Color.white).controlSize(.small)
                            } else {
                                Image(systemName: "photo.on.rectangle")
                            }
                            Text("Photos")
                        }
                    }
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, dp(14))
                    .padding(.vertical, dp(10))
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.black.opacity(0.68), in: Capsule())
                    .disabled(isDecodingPhoto)
                    .accessibilityLabel("Choose QR code from Photos")

                    Button {
                        finish(onPasteCode)
                    } label: {
                        Label(hermes ? String(localized: "Enter Address") : String(localized: "Paste Code"), systemImage: hermes ? "keyboard" : "doc.on.clipboard")
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, dp(14))
                            .padding(.vertical, dp(10))
                            .frame(minWidth: 44, minHeight: 44)
                            .background(Color.black.opacity(0.68), in: Capsule())
                    }
                }
                .padding(.bottom, dp(28))
                .padding(.horizontal, dp(20))
            }
        }
        .animation(InkBotMotion.swiftUI(.snappy), value: scanError)
    }
    #endif

    private func fallbackView(symbol: String, tint: Color, title: String, message: String,
                              showOpenSettings: Bool, showRetry: Bool) -> some View {
        ScrollView {
            VStack(spacing: dp(20)) {
                Image(systemName: symbol)
                    .font(Font.inkBotSystem(size: 52, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(.top, dp(28))
                    .accessibilityHidden(true)

                VStack(spacing: dp(8)) {
                    Text(title)
                        .font(Font.inkBot(.title2, weight: .bold))
                        .foregroundStyle(Color.inkBotLabel)
                        .multilineTextAlignment(.center)
                    Text(message)
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, dp(24))

                if let scanError {
                    HStack(spacing: dp(8)) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.inkBotOrange)
                            .accessibilityHidden(true)
                        Text(scanError)
                            .font(Font.inkBot(.footnote))
                            .foregroundStyle(Color.inkBotLabel2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(dp(12))
                    .background(
                        RoundedRectangle(cornerRadius: InkBotShape.radius(12, .card), style: .continuous)
                            .fill(Color(uiColor: InkBotPalette.card))
                    )
                    .padding(.horizontal, dp(24))
                }

                VStack(spacing: dp(12)) {
                    if showOpenSettings {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        } label: {
                            Label("Open Settings", systemImage: "gear")
                                .font(Font.inkBot(.headline))
                                .frame(maxWidth: .infinity)
                        }
                        .inkBotGlassProminentButtonStyle()
                        .tint(Color.inkBotTint)
                        .controlSize(.large)
                    }

                    if isDecodingPhoto { ProgressView(String(localized: "Reading QR code…")) }
                    Button { choosingFile = true } label: {
                        Label(DeviceWord.isMac ? String(localized: "Choose Image from Finder") : String(localized: "Choose Image from Files"), systemImage: "folder")
                            .font(Font.inkBot(.headline))
                            .frame(maxWidth: .infinity)
                    }
                    .inkBotGlassButtonStyle()
                    .controlSize(.large)
                    .disabled(isDecodingPhoto)
                    .accessibilityIdentifier("\(mode.rawValue)-qr-choose-file")

                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label("Choose QR from Photos", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .font(Font.inkBot(.headline))
                    .inkBotGlassButtonStyle()
                    .controlSize(.large)
                    .disabled(isDecodingPhoto)
                    .accessibilityIdentifier("\(mode.rawValue)-qr-choose-photo")

                    Button {
                        finish(onPasteCode)
                    } label: {
                        Label(hermes ? String(localized: "Enter Address") : String(localized: "Paste Setup Code"), systemImage: hermes ? "keyboard" : "doc.on.clipboard")
                            .font(Font.inkBot(.headline))
                            .frame(maxWidth: .infinity)
                    }
                    .inkBotGlassButtonStyle()
                    .controlSize(.large)
                    .accessibilityIdentifier("\(mode.rawValue)-qr-paste-fallback")

                    if showRetry {
                        Button("Try Camera Again") {
                            Task { await evaluateAvailability(requestPermissionIfNeeded: true) }
                        }
                        .font(Font.inkBot(.subheadline, weight: .medium))
                        .foregroundStyle(Color.inkBotTintText)
                        .padding(.top, dp(4))
                    }
                }
                .padding(.horizontal, dp(24))
            }
            .padding(.bottom, dp(32))
        }
        .background(Color.inkBotPage.ignoresSafeArea())
    }

    private func reviewAddress(_ address: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: dp(16)) {
                Text("Check the server address")
                    .font(Font.inkBot(.title2, weight: .bold))
                Text(verbatim: address)
                    .font(Font.inkBot(.body))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hermes-qr-address")
                Text("Compare this address with the one on your computer before continuing.")
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                Button {
                    finish { onAddress(address) }
                } label: {
                    Text("Use This Address").frame(maxWidth: .infinity)
                }
                .inkBotGlassProminentButtonStyle()
                .controlSize(.large)
                .accessibilityIdentifier("hermes-qr-confirm")
            }
            .padding(dp(24))
        }
    }

    private func evaluateAvailability(requestPermissionIfNeeded: Bool) async {
        if case .review = availability { return }
        #if targetEnvironment(macCatalyst)
        availability = .unavailable(String(localized: "Choose a screenshot of your OpenClaw QR code from Finder or Photos, or paste the setup code."))
        #else
        guard DataScannerViewController.isSupported else {
            availability = .unavailable(String(localized: "Live camera QR scanning isn’t supported on this device. Choose a QR image from Photos or paste a setup code instead."))
            return
        }
        var status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined, requestPermissionIfNeeded {
            _ = await AVCaptureDevice.requestAccess(for: .video)
            if case .review = availability { return }
            status = AVCaptureDevice.authorizationStatus(for: .video)
        }
        switch status {
        case .authorized:
            if DataScannerViewController.isAvailable {
                availability = .ready
            } else {
                availability = .unavailable(String(localized: "Camera scanning is temporarily unavailable. Choose a QR image from Photos or paste a setup code."))
            }
        case .denied, .notDetermined:
            availability = .cameraDenied
        case .restricted:
            availability = .cameraRestricted
        @unknown default:
            availability = .unavailable(String(localized: "Camera access is unavailable on this device."))
        }
        #endif
    }

    private func finish(_ action: () -> Void) {
        guard !finished else { return }
        finished = true
        torchEnabled = false
        qrImage = nil
        action()
    }

    private func decode(_ source: QRImage) async {
        scanError = nil
        let result: GatewayQRMode.Scan
        let decoder = mode
        switch source {
        case .photo(let item):
            let data = try? await item.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            result = await Task.detached(priority: .userInitiated) {
                data.map(decoder.decodeImage) ?? .invalid(OpenClawSetupCodeError.unreadableImage.userMessage)
            }.value
        case .file(let url):
            result = await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                    return GatewayQRMode.Scan.invalid(OpenClawSetupCodeError.unreadableImage.userMessage)
                }
                return decoder.decodeImage(data)
            }.value
        }
        guard !Task.isCancelled, !finished, qrImage == source else { return }
        qrImage = nil
        receive(result)
    }

    private func receive(_ result: GatewayQRMode.Scan) {
        guard !finished else { return }
        if case .review = availability { return }
        switch result {
        case .address(let address):
            // Let the person inspect the destination before a probe, Access lookup, or form mutation.
            torchEnabled = false
            qrImage = nil
            availability = .review(address)
            Haptics.play(.selection)
        case .setup(let link):
            Haptics.play(.success)
            finish { onSetupLink(link) }
        case .invalid(let message):
            guard scanError != message else { return }
            showScanError(message)
            Haptics.play(.error)
        }
    }

    private func showScanError(_ message: String) {
        InkBotAnnounce.say(message, priority: .high, coalesce: true)
        scanError = message
    }

    private static var cameraScannerSupported: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        DataScannerViewController.isSupported
        #endif
    }

    private static var deviceHasTorch: Bool {
        AVCaptureDevice.default(for: .video)?.hasTorch == true
    }
}

#if !targetEnvironment(macCatalyst)
private struct GatewayDataScannerRepresentable: UIViewControllerRepresentable {
    @Binding var torchEnabled: Bool
    let mode: GatewayQRMode
    let onScan: (GatewayQRMode.Scan) -> Void
    let onUnavailable: (String) -> Void

    func makeUIViewController(context: Context) -> GatewayDataScannerContainer {
        GatewayDataScannerContainer(
            delegate: context.coordinator,
            multiple: mode == .hermes,
            onStartError: { message in context.coordinator.reportUnavailable(message) }
        )
    }

    func updateUIViewController(_ uiViewController: GatewayDataScannerContainer, context _: Context) {
        uiViewController.setTorchEnabled(torchEnabled)
    }

    static func dismantleUIViewController(_ uiViewController: GatewayDataScannerContainer, coordinator _: Coordinator) {
        uiViewController.stopScanningAndDisableTorch()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: GatewayDataScannerRepresentable
        private var handled = false
        private var reportedUnavailable = false
        private var lastInvalidAt: Date = .distantPast

        init(parent: GatewayDataScannerRepresentable) { self.parent = parent }

        func reportUnavailable(_ message: String) {
            guard !reportedUnavailable else { return }
            reportedUnavailable = true
            parent.onUnavailable(message)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !handled else { return }
            let visible = parent.mode == .hermes ? allItems : items
            let payloads = visible.compactMap { item -> String? in
                guard case .barcode(let barcode) = item else { return nil }
                return barcode.payloadStringValue
            }
            guard !payloads.isEmpty else { return }
            let scan = parent.mode.parse(payloads)
            if case .invalid = scan {
                let now = Date()
                guard now.timeIntervalSince(lastInvalidAt) >= 2.0 else { return }
                lastInvalidAt = now
                parent.onScan(scan)
                return
            }
            handled = true
            dataScanner.stopScanning()
            parent.onScan(scan)
        }

        func dataScanner(_ scanner: DataScannerViewController, didRemove _: [RecognizedItem], allItems: [RecognizedItem]) {
            if parent.mode == .hermes, allItems.count == 1 {
                dataScanner(scanner, didAdd: allItems, allItems: allItems)
            }
        }

        func dataScanner(_: DataScannerViewController, becameUnavailableWithError _: DataScannerViewController.ScanningUnavailable) {
            reportUnavailable(String(localized: "Camera became unavailable on this device."))
        }
    }
}

@MainActor
private final class GatewayDataScannerContainer: UIViewController {
    private let scanner: DataScannerViewController
    private let onStartError: (String) -> Void
    private var hasStarted = false

    init(delegate: DataScannerViewControllerDelegate, multiple: Bool, onStartError: @escaping (String) -> Void) {
        scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                            recognizesMultipleItems: multiple, isHighlightingEnabled: true)
        self.onStartError = onStartError
        super.init(nibName: nil, bundle: nil)
        scanner.delegate = delegate
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("not from a storyboard") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        addChild(scanner)
        scanner.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scanner.view)
        NSLayoutConstraint.activate([
            scanner.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scanner.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scanner.view.topAnchor.constraint(equalTo: view.topAnchor),
            scanner.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        scanner.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStarted else { return }
        do {
            try scanner.startScanning()
            hasStarted = true
        } catch {
            onStartError(String(localized: "Couldn’t start the QR scanner. Choose a QR image from Photos or paste a setup code."))
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopScanningAndDisableTorch()
    }

    func stopScanningAndDisableTorch() {
        if hasStarted {
            scanner.stopScanning()
            hasStarted = false
        }
        setTorchEnabled(false)
    }

    func setTorchEnabled(_ enabled: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch, device.isTorchAvailable else { return }
        let mode: AVCaptureDevice.TorchMode = enabled ? .on : .off
        guard device.torchMode != mode else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = mode
            device.unlockForConfiguration()
        } catch {}
    }
}
#endif
