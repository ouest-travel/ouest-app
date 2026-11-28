import Testing
import Foundation
import PDFKit
import UIKit
@testable import Ouest

@Suite("Import PDF")
struct ImportPDFTests {

    // MARK: - Fixtures

    /// A real, parseable PDF with the given number of blank pages.
    private func pdfData(pages: Int) -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for _ in 0..<pages { context.beginPage() }
        }
    }

    /// An attachment with chosen numbers, for exercising the totals without
    /// building megabytes of real PDF.
    private func attached(bytes: Int, pages: Int) -> ImportPDF {
        ImportPDF(fileName: "attached.pdf", data: Data(count: bytes), pageCount: pages)
    }

    // MARK: - Rules

    // The limits apply to the whole import, not to each file. Everything
    // attached goes up in one request body and into one context window, so
    // three files that each pass alone can still be too much together.
    @Test("Size is capped across every attached PDF, not per file")
    func sizeLimitIsATotal() {
        let half = ImportPDF.maxTotalBytes / 2
        let existing = [attached(bytes: half, pages: 1)]

        #expect(ImportPDF.rejection(byteCount: half, pageCount: 1, isEncrypted: false, alreadyAttached: existing) == nil)
        #expect(ImportPDF.rejection(byteCount: half + 1, pageCount: 1, isEncrypted: false, alreadyAttached: existing) == .tooLarge)
    }

    @Test("Pages are capped across every attached PDF, not per file")
    func pageLimitIsATotal() {
        let existing = [attached(bytes: 10, pages: ImportPDF.maxTotalPages - 5)]

        #expect(ImportPDF.rejection(byteCount: 10, pageCount: 5, isEncrypted: false, alreadyAttached: existing) == nil)
        #expect(ImportPDF.rejection(byteCount: 10, pageCount: 6, isEncrypted: false, alreadyAttached: existing) == .tooManyPages)
    }

    @Test("A file exactly at the limits is accepted")
    func limitsAreInclusive() {
        #expect(ImportPDF.rejection(
            byteCount: ImportPDF.maxTotalBytes,
            pageCount: ImportPDF.maxTotalPages,
            isEncrypted: false,
            alreadyAttached: []
        ) == nil)
    }

    @Test("No more PDFs can be attached once the file limit is reached")
    func fileCountLimit() {
        let full = Array(repeating: attached(bytes: 10, pages: 1), count: ImportPDF.maxFiles)
        #expect(ImportPDF.rejection(byteCount: 10, pageCount: 1, isEncrypted: false, alreadyAttached: full) == .tooManyFiles)
    }

    // Claude can't open an encrypted PDF. Catching it on the device gives the
    // reason straight away instead of a failed import half a minute later.
    // A locked PDF also reports zero pages, and "couldn't be read" would send
    // the user off re-exporting a file that is fine.
    @Test("A locked PDF is reported as password protected, not unreadable")
    func encryptionWinsOverZeroPages() {
        #expect(ImportPDF.rejection(byteCount: 10, pageCount: 0, isEncrypted: true, alreadyAttached: []) == .passwordProtected)
    }

    // The request limits in the Edge Function mirror these. If they drift,
    // the app accepts a file the server then refuses after the upload.
    @Test("Limits match the ones the Edge Function enforces")
    func limitsMatchTheServer() {
        #expect(ImportPDF.maxFiles == 3)
        #expect(ImportPDF.maxTotalBytes == 5 * 1024 * 1024)
        // 30 pages at up to ~4,500 tokens each must fit a 200K context window
        // with room for the prompt and a 16K-token itinerary.
        #expect(ImportPDF.maxTotalPages * 4_500 + 16_384 < 200_000)
    }

    // MARK: - Loading real files

    @Test("A real PDF is attached with its page count")
    func loadsARealPDF() throws {
        let pdf = try ImportPDF.make(fileName: "Hotel.pdf", data: pdfData(pages: 3), alreadyAttached: [])
        #expect(pdf.fileName == "Hotel.pdf")
        #expect(pdf.pageCount == 3)
    }

    // The picker only offers PDFs, but a file can carry the extension and
    // still not be one (a renamed image, a download cut short).
    @Test("Bytes that are not a PDF are rejected as unreadable")
    func rejectsNonPDFData() {
        #expect(throws: ImportPDF.Rejection.unreadable) {
            try ImportPDF.make(fileName: "notes.pdf", data: Data("just some text".utf8), alreadyAttached: [])
        }
        #expect(throws: ImportPDF.Rejection.unreadable) {
            try ImportPDF.make(fileName: "empty.pdf", data: Data(), alreadyAttached: [])
        }
    }

    @Test("A password-protected PDF is rejected before it is sent")
    func rejectsPasswordProtectedPDF() throws {
        let document = try #require(PDFDocument(data: pdfData(pages: 1)))
        let locked = try #require(document.dataRepresentation(options: [
            PDFDocumentWriteOption.userPasswordOption: "secret",
            PDFDocumentWriteOption.ownerPasswordOption: "owner",
        ]))

        #expect(throws: ImportPDF.Rejection.passwordProtected) {
            try ImportPDF.make(fileName: "Ticket.pdf", data: locked, alreadyAttached: [])
        }
    }

    @Test("A real PDF that takes the import over the page total is rejected")
    func realPDFOverPageTotal() {
        let existing = [attached(bytes: 10, pages: ImportPDF.maxTotalPages)]
        #expect(throws: ImportPDF.Rejection.tooManyPages) {
            try ImportPDF.make(fileName: "Guide.pdf", data: pdfData(pages: 1), alreadyAttached: existing)
        }
    }

    // MARK: - Request body

    // A text-only import must look exactly as it did before PDFs existed, so
    // it keeps working against an Edge Function that hasn't been redeployed.
    @Test("A text-only import sends no pdfs key")
    func textOnlyPayloadOmitsPDFs() throws {
        let payload = ImportItineraryPayload(
            tripId: UUID(), userId: UUID(), inputText: "Three days in Lisbon",
            startDate: nil, endDate: nil
        )
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        #expect(json["pdfs"] == nil)
        #expect(json["inputType"] as? String == "import")
    }

    // The function hands `data` to Claude as a base64 document block, so it
    // has to decode back to the exact bytes the user picked.
    @Test("An attached PDF is sent as base64 that decodes to the original file")
    func pdfPayloadRoundTrips() throws {
        let original = pdfData(pages: 1)
        let payload = ImportItineraryPayload(
            tripId: UUID(), userId: UUID(), inputText: "",
            startDate: nil, endDate: nil,
            pdfs: [.init(fileName: "Flight.pdf", data: original.base64EncodedString())]
        )
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        let pdfs = try #require(json["pdfs"] as? [[String: String]])
        #expect(pdfs.count == 1)
        #expect(pdfs[0]["fileName"] == "Flight.pdf")
        #expect(Data(base64Encoded: pdfs[0]["data"] ?? "") == original)
    }
}
