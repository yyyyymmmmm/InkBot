#if canImport(UIKit)
import SwiftUI
import UIKit

extension MediaKinds {
    nonisolated static func iconLabel(_ kind: Kind, fileName: String?) -> String {
        if let fileName {
            let name = fileName.contains("://") ? URL(string: fileName)?.lastPathComponent ?? fileName : fileName
            let suffix = ext(name)
            if !suffix.isEmpty, suffix.utf8.count <= 64,
               suffix.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-_+".unicodeScalars.contains($0) }) {
                return suffix.count > 6 ? String(suffix.prefix(5)) + "…" : suffix
            }
            return "file"
        }
        switch kind {
        case .image: return "img"
        case .video: return "video"
        case .audio: return "audio"
        case .pdf: return "pdf"
        case .word: return "doc"
        case .slides: return "ppt"
        case .table: return "xls"
        case .text: return "txt"
        case .code: return "code"
        case .web: return "html"
        case .archive: return "zip"
        case .app: return "app"
        case .document: return "doc"
        case .folder, .other: return "file"
        }
    }

    nonisolated static func icon(_ kind: Kind) -> UIImage? {
        icon(kind, fileName: nil)
    }

    nonisolated static func icon(_ kind: Kind, fileName: String?) -> UIImage? {
        let fallback: SharedFileIcon.Artwork
        switch kind {
        case .folder: return UIImage(systemName: "folder")
        case .image: fallback = .image
        case .video: fallback = .video
        case .audio: fallback = .audio
        case .word: fallback = .word
        case .table: fallback = .excel
        case .slides: fallback = .slides
        case .pdf: fallback = .pdf
        case .text: fallback = .text
        case .code, .web: fallback = .code
        case .archive: fallback = .archive
        case .app: fallback = .pkg
        case .document, .other: fallback = .unknown
        }
        return SharedFileIcon.image(for: fileName ?? "", fallback: fallback)
    }
}

struct MediaKindIcon: View {
    let kind: MediaKinds.Kind
    let fileName: String
    let size: CGFloat

    var body: some View {
        if let icon = MediaKinds.icon(kind, fileName: fileName) {
            Image(uiImage: icon).renderingMode(kind == .folder ? .template : .original)
                .resizable().scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}
#endif