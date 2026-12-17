// [file-kinds] The family appearance table behind every file row: chat attachments' paper thumbnails
// (`PaperAttachmentThumb`), their SF Symbol glyphs, the resource library's `ArtifactRowView` and the Files lists all
// ask `MediaKinds` for the kind and this file for its color and badge word. Do not switch on a file extension anywhere
// else — add the family here and in `MediaKinds`.

#if canImport(UIKit)
import UIKit

extension MediaKinds {
    /// The family color of a file kind (the paper thumbnail's badge and the SF Symbol glyph share it).
    /// Reds for PDF, green for spreadsheets, blue for Word, orange-red for slides, violet for audio/video, etc.
    static func color(_ kind: Kind) -> UIColor {
        switch kind {
        case .pdf: return UIColor(red: 0.85, green: 0.17, blue: 0.22, alpha: 1)
        case .archive: return UIColor(red: 0.78, green: 0.43, blue: 0.05, alpha: 1)
        case .audio, .video: return UIColor(red: 0.49, green: 0.30, blue: 0.87, alpha: 1)
        case .word, .folder, .other: return UIColor(red: 0.07, green: 0.44, blue: 0.83, alpha: 1)
        case .slides: return UIColor(red: 0.90, green: 0.38, blue: 0.10, alpha: 1)
        case .table: return UIColor(red: 0.13, green: 0.62, blue: 0.28, alpha: 1)
        case .code: return UIColor(red: 0.07, green: 0.52, blue: 0.60, alpha: 1)
        case .web: return UIColor(red: 0.00, green: 0.55, blue: 0.78, alpha: 1)
        case .image: return UIColor(red: 0.00, green: 0.58, blue: 0.52, alpha: 1)
        case .text: return UIColor(red: 0.42, green: 0.44, blue: 0.48, alpha: 1)
        case .app: return UIColor(red: 0.72, green: 0.25, blue: 0.62, alpha: 1)
        case .document: return UIColor(red: 0.36, green: 0.38, blue: 0.62, alpha: 1)
        }
    }

    /// The short badge word on a paper thumbnail: the real extension when it is short enough to read ("DOCX",
    /// "PDF"), else the family's standard word.
    static func badgeWord(fileName: String, kind: Kind) -> String {
        let ext = (fileName as NSString).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !ext.isEmpty && ext.count <= 4 { return ext }
        switch kind {
        case .pdf: return "PDF"
        case .word: return "DOC"
        case .slides: return "PPT"
        case .table: return "CSV"
        case .code: return "CODE"
        case .web: return "HTML"
        case .text: return "TXT"
        case .audio: return "AUD"
        case .video: return "VID"
        case .archive: return "ZIP"
        case .image: return "IMG"
        case .app: return "APP"
        case .document: return "EPUB"
        case .folder, .other: return "DOC"
        }
    }
}
#endif
