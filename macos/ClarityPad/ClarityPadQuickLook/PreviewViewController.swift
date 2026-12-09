import Foundation
import QuickLookUI
import UniformTypeIdentifiers

/// Data-based Quick Look preview provider rendering Markdown notes into
/// sandbox-safe static HTML + CSS for Finder Spacebar previews.
final class PreviewViewController: QLPreviewProvider, QLPreviewingController {
    private static let maxPreviewBytes = 4 * 1024 * 1024

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let fileURL = request.fileURL
        let hasScopedAccess = fileURL.startAccessingSecurityScopedResource()
        defer {
            if hasScopedAccess {
                fileURL.stopAccessingSecurityScopedResource()
            }
        }

        let rawData = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let wasTruncated = rawData.count > Self.maxPreviewBytes
        let boundedData = wasTruncated ? rawData.prefix(Self.maxPreviewBytes) : rawData[...]
        var markdown = Self.decodeText(Data(boundedData))
        if wasTruncated {
            markdown += "\n\n---\n\n*Preview truncated at 4 MB. Open in ClarityPad to read the full document.*"
        }

        let title = fileURL.lastPathComponent
        let html = QuickLookMarkdownHTML.render(markdown: markdown, title: title)
        let htmlData = Data(html.utf8)

        let reply = QLPreviewReply(
            dataOfContentType: .html,
            contentSize: CGSize(width: 820, height: 960)
        ) { replyToUpdate in
            replyToUpdate.stringEncoding = .utf8
            replyToUpdate.title = title
            return htmlData
        }
        reply.stringEncoding = .utf8
        reply.title = title
        return reply
    }

    private static func decodeText(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        return String(decoding: data, as: UTF8.self)
    }
}
