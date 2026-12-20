// [device-access] Only search requires PhotoKit permission. Sending always requires a new selection.

import Foundation
import ImageIO
import Photos
import PhotosUI
import UniformTypeIdentifiers

enum PhotosAccess: DeviceAccessHandler {
    static let kind = DeviceAccess.Kind.photos

    static var permission: DeviceAccessPermission {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: .allowed
        case .limited: .limited
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    static func requestPermission(turningOn key: String) async -> Bool {
        guard key == "find" else { return key == "send" }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static var permissionNote: String? {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .limited: String(localized: "\(AppIdentity.current.displayName) can see only the photos you chose in \(DeviceWord.settingsApp).")
        default: nil
        }
    }

    static func answer(_ request: DeviceAccess.Request, scopes: Set<String>) async -> DeviceAccess.Answer {
        switch request.op {
        case "photos.search":
            guard scopes.contains("find"), permission == .allowed || permission == .limited else {
                return .unavailable(DeviceAccess.notAllowedWords(.photos))
            }
            return await PhotosLookup.search(request)
        case "photos.get":
            guard scopes.contains("send") else { return .unavailable(DeviceAccess.notAllowedWords(.photos)) }
            let maxPixels = min(max(request.int("max_pixels") ?? 1600, 64), 2048)
            return await DevicePhotoSelection(maxPixels: maxPixels).pick()
        default: return .unavailable(DeviceAccess.unknownWords)
        }
    }
}

@MainActor private final class DevicePhotoSelection: DeviceSelection, PHPickerViewControllerDelegate {
    private let maxPixels: Int
    init(maxPixels: Int) { self.maxPixels = maxPixels }

    func pick() async -> DeviceAccess.Answer {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        return await present(picker)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard results.count == 1, let provider = results.first?.itemProvider else {
            finish(.unavailable("No photo selected."))
            return
        }
        // The temporary URL is only valid inside the provider's callback. Never copy the source file.
        loading = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { @Sendable [weak self, maxPixels] url, _ in
            let answer: DeviceAccess.Answer
            if let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                answer = PhotosLookup.selectedImage(source, maxPixels: maxPixels)
            } else {
                answer = .failed("That photo couldn’t be opened.")
            }
            Task { @MainActor in self?.finish(answer) }
        }
    }
}
