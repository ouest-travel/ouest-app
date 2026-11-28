import Foundation
import PDFKit

/// A PDF the user attached to Import with AI: a booking confirmation, a
/// travel agent's plan, a saved guide.
///
/// The file travels inline (base64) in the same request body as the pasted
/// text, the way every other import source does. It is never written to
/// Supabase Storage or to disk, so there is nothing to clean up afterwards.
///
/// The limits keep that one request small enough for the Edge Function and
/// the documents readable inside the model's context window. The function
/// checks count and size again, because a client can't be trusted.
struct ImportPDF: Identifiable, Equatable, Sendable {
    let id = UUID()
    let fileName: String
    let data: Data
    let pageCount: Int

    var byteCount: Int { data.count }

    // MARK: - Limits (per import, across every attached PDF)

    /// Flights, a hotel and one plan or guide covers a typical trip.
    static let maxFiles = 3

    /// Base64 inflates this by a third inside a JSON body the Edge Function
    /// holds in memory more than once. Mirrored by `MAX_PDF_TOTAL_BYTES` in
    /// `supabase/functions/ai-itinerary/index.ts`; change both together.
    static let maxTotalBytes = 5 * 1024 * 1024

    /// A page costs up to roughly 4,500 tokens (its text plus its image), so
    /// 30 pages still leaves room for the prompt and the generated itinerary
    /// in a 200K-token context window. The API's own cap is 100 pages.
    static let maxTotalPages = 30

    // MARK: - Rejections

    /// Why a picked file can't be attached. Each message says what to do next.
    enum Rejection: LocalizedError, Equatable {
        case unreadable
        case passwordProtected
        case tooManyFiles
        case tooLarge
        case tooManyPages

        var errorDescription: String? {
            switch self {
            case .unreadable:
                "That file couldn't be read as a PDF. Try saving or exporting it again."
            case .passwordProtected:
                "That PDF is password protected. Save an unlocked copy and attach that instead."
            case .tooManyFiles:
                "You can attach up to \(ImportPDF.maxFiles) PDFs to one import."
            case .tooLarge:
                "PDFs can add up to \(ImportPDF.maxTotalBytes / (1024 * 1024)) MB per import. Try a smaller file."
            case .tooManyPages:
                "PDFs can add up to \(ImportPDF.maxTotalPages) pages per import. Attach only the pages with your plans."
            }
        }
    }

    // MARK: - Rules

    /// The first rule a candidate PDF breaks, or nil when it can be attached.
    /// Pure numbers in, so the rules are testable without a real file.
    static func rejection(
        byteCount: Int,
        pageCount: Int,
        isEncrypted: Bool,
        alreadyAttached: [ImportPDF]
    ) -> Rejection? {
        if alreadyAttached.count >= maxFiles { return .tooManyFiles }
        // Encryption is checked before page count: a locked PDF reports zero
        // pages, and "password protected" is the more useful thing to say.
        if isEncrypted { return .passwordProtected }
        if byteCount == 0 || pageCount == 0 { return .unreadable }
        if alreadyAttached.reduce(byteCount, { $0 + $1.byteCount }) > maxTotalBytes { return .tooLarge }
        if alreadyAttached.reduce(pageCount, { $0 + $1.pageCount }) > maxTotalPages { return .tooManyPages }
        return nil
    }

    // MARK: - Loading

    /// Builds an attachment from raw bytes, or throws the `Rejection`.
    static func make(fileName: String, data: Data, alreadyAttached: [ImportPDF]) throws -> ImportPDF {
        guard let document = PDFDocument(data: data) else { throw Rejection.unreadable }
        if let rejection = rejection(
            byteCount: data.count,
            pageCount: document.pageCount,
            isEncrypted: document.isEncrypted,
            alreadyAttached: alreadyAttached
        ) {
            throw rejection
        }
        return ImportPDF(fileName: fileName, data: data, pageCount: document.pageCount)
    }

    /// Reads a file chosen in the system document picker.
    static func load(from url: URL, alreadyAttached: [ImportPDF]) throws -> ImportPDF {
        // Picker URLs sit outside the sandbox and need scoped access.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        // Check the size on disk first so an oversized file is never read into memory.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxTotalBytes {
            throw Rejection.tooLarge
        }
        guard let data = try? Data(contentsOf: url) else { throw Rejection.unreadable }
        return try make(fileName: url.lastPathComponent, data: data, alreadyAttached: alreadyAttached)
    }
}
