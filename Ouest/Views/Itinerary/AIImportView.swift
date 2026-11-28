import SwiftUI
import PDFKit
import UniformTypeIdentifiers

/// Paste-anything-AI-extracts-an-itinerary view.
///
/// Users paste:
///   • TikTok / Instagram / YouTube / blog URLs (server-side fetches OG tags + page text)
///   • Captions / transcripts / their own freeform notes (used directly)
///
/// They can also attach PDFs (booking confirmations, an agent's plan, a saved
/// guide), which are sent whole alongside the text. See `ImportPDF` for the limits.
///
/// On submit, the Edge Function calls Claude, populates `itinerary_days` +
/// `itinerary_activities`, and we re-fetch the itinerary in the parent ViewModel.
struct AIImportView: View {

    let trip: Trip
    @Bindable var viewModel: ItineraryViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthViewModel.self) private var authViewModel

    @State private var inputText: String = ""
    @State private var appeared = false
    @FocusState private var inputFocused: Bool
    @State private var showConsent = false
    @State private var pdfs: [ImportPDF] = []
    @State private var showPDFPicker = false
    @State private var pdfError: String?

    private var trimmed: String {
        inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canImport: Bool {
        (trimmed.count >= 10 || !pdfs.isEmpty) && !viewModel.isGeneratingAI
    }

    /// A PDF is sent whole and can hold details the plain itinerary consent
    /// says we never send, so attaching one asks for its own consent.
    private var consentPurpose: AIConsent.Purpose {
        pdfs.isEmpty ? .itinerary : .itineraryWithPDFs
    }

    private var characterCount: Int { trimmed.count }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isGeneratingAI {
                    loadingView
                } else {
                    formView
                }
            }
            .navigationTitle("Import with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // During import, the leading button becomes "Minimize" so
                    // the user can dismiss the sheet without aborting the
                    // background Task. The parent shows a floating banner that
                    // reopens this sheet when tapped.
                    if viewModel.isGeneratingAI {
                        Button {
                            HapticFeedback.light()
                            dismiss()
                        } label: {
                            Label("Minimize", systemImage: "chevron.down")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(OuestTheme.Colors.brand)
                        }
                        .accessibilityLabel("Minimize")
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .alert(
                "Couldn't import itinerary",
                isPresented: aiErrorBinding,
                presenting: viewModel.aiError
            ) { _ in
                Button("OK", role: .cancel) { viewModel.aiError = nil }
            } message: { msg in
                Text(msg)
            }
            .aiConsentSheet(isPresented: $showConsent, includesPastedText: true, purpose: consentPurpose) {
                runImport()
            }
            .fileImporter(
                isPresented: $showPDFPicker,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: true
            ) { result in
                attachPickedPDFs(result)
            }
            .onAppear {
                withAnimation(OuestTheme.Anim.smooth) {
                    appeared = true
                }
                // Auto-focus the text editor after a brief delay
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    inputFocused = true
                }
            }
        }
    }

    // MARK: - Form

    private var formView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OuestTheme.Spacing.xxl) {
                header

                supportedSourcesCard

                proTipCard

                inputSection

                importButton

                fineprint
            }
            .padding(.horizontal, OuestTheme.Spacing.lg)
            .padding(.vertical, OuestTheme.Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
            HStack(spacing: OuestTheme.Spacing.sm) {
                Image(systemName: "wand.and.stars")
                    .font(.title2)
                    .foregroundStyle(OuestTheme.Colors.inkGradient)
                Text("Paste anything")
                    .font(OuestTheme.Typography.screenTitle)
                    .foregroundStyle(OuestTheme.Colors.textPrimary)
            }
            Text("Drop a link, caption, PDF or quick description and we'll turn it into a real itinerary for \(trip.destination).")
                .font(.subheadline)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
        }
        .fadeSlideIn(isVisible: appeared, delay: 0)
    }

    private var supportedSourcesCard: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
            Text("Works with")
                .font(OuestTheme.Typography.micro)
                .fontWeight(.semibold)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
                .textCase(.uppercase)
                .tracking(0.8)

            FlowingRow {
                sourcePill("Blog posts",       icon: "doc.text.fill")
                sourcePill("TikTok",           icon: "play.rectangle.fill")
                sourcePill("Instagram",        icon: "camera.fill")
                sourcePill("Reels",            icon: "film.fill")
                sourcePill("YouTube",          icon: "play.tv.fill")
                sourcePill("Your own notes",   icon: "note.text")
                sourcePill("PDFs",             icon: "doc.richtext.fill")
            }
        }
        .fadeSlideIn(isVisible: appeared, delay: 0.05)
    }

    // MARK: - Pro Tip Callout

    private var proTipCard: some View {
        HStack(alignment: .top, spacing: OuestTheme.Spacing.md) {
            Image(systemName: "lightbulb.fill")
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(
                    LinearGradient(
                        colors: [.orange, .pink],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                // Concatenated single Text so SwiftUI treats it as one line
                // and doesn't line-break between "Pro tip" and the tip body.
                (
                    Text("Pro tip").fontWeight(.bold).foregroundStyle(OuestTheme.Colors.textPrimary)
                    + Text("  ·  ").foregroundStyle(OuestTheme.Colors.textSecondary)
                    + Text("YouTube + travel blogs work best").foregroundStyle(OuestTheme.Colors.textSecondary)
                )
                .font(OuestTheme.Typography.caption)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                Text("Travel YouTubers paste day-by-day breakdowns in their video descriptions, and blogs have full article text — both extract almost perfectly. TikTok and Instagram captions work too, just shorter.")
                    .font(OuestTheme.Typography.micro)
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(OuestTheme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: OuestTheme.Radius.md)
                .fill(OuestTheme.Colors.brandLight)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OuestTheme.Radius.md)
                .strokeBorder(OuestTheme.Colors.brand.opacity(0.18), lineWidth: 1)
        }
        .fadeSlideIn(isVisible: appeared, delay: 0.08)
    }

    private func sourcePill(_ label: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
            Text(label)
                .font(OuestTheme.Typography.micro)
                .fontWeight(.medium)
        }
        .padding(.horizontal, OuestTheme.Spacing.sm)
        .padding(.vertical, 5)
        .background(OuestTheme.Colors.surfaceSecondary)
        .foregroundStyle(OuestTheme.Colors.textSecondary)
        .clipShape(Capsule())
    }

    // MARK: - Input

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
            HStack {
                Text("Your input")
                    .font(OuestTheme.Typography.sectionTitle)
                Spacer()
                Button {
                    pasteFromClipboard()
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                        .font(OuestTheme.Typography.caption)
                        .foregroundStyle(OuestTheme.Colors.brand)
                }
                .buttonStyle(.plain)
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $inputText)
                    .focused($inputFocused)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(OuestTheme.Spacing.md)
                    .frame(minHeight: 180, maxHeight: 320)
                    .background(OuestTheme.Colors.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
                    .autocorrectionDisabled(false)

                // Placeholder overlay
                if inputText.isEmpty {
                    Text("e.g. paste a TikTok link or describe what you want — \"3 days in Lisbon, hidden tapas spots, viewpoints, lots of walking\"")
                        .font(.body)
                        .foregroundStyle(OuestTheme.Colors.textSecondary.opacity(0.5))
                        .padding(.horizontal, OuestTheme.Spacing.md + 4)
                        .padding(.vertical, OuestTheme.Spacing.md + 8)
                        .allowsHitTesting(false)
                }
            }

            // Character count + helper line
            HStack(spacing: OuestTheme.Spacing.xs) {
                Image(systemName: inputHelperIsReady ? "checkmark.circle.fill" : "info.circle")
                    .font(.caption2)
                    .foregroundStyle(inputHelperIsReady ? OuestTheme.Colors.success : OuestTheme.Colors.textSecondary)
                Text(inputHelperText)
                    .font(OuestTheme.Typography.micro)
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                Spacer()
            }

            pdfSection
        }
        .fadeSlideIn(isVisible: appeared, delay: 0.1)
    }

    private var inputHelperIsReady: Bool {
        characterCount >= 10 || !pdfs.isEmpty
    }

    private var inputHelperText: String {
        if characterCount >= 10 { return "\(characterCount) characters — looks good" }
        if pdfs.count == 1 { return "PDF attached. Notes are optional." }
        if pdfs.count > 1 { return "\(pdfs.count) PDFs attached. Notes are optional." }
        return "Paste at least a short caption or link, or add a PDF"
    }

    // MARK: - PDFs

    private var pdfSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
            ForEach(pdfs) { pdf in
                ImportPDFRow(pdf: pdf) { remove(pdf) }
                    .transition(.opacity)
            }

            if pdfs.count < ImportPDF.maxFiles {
                Button {
                    inputFocused = false
                    showPDFPicker = true
                } label: {
                    Label(pdfs.isEmpty ? "Add a PDF" : "Add another PDF", systemImage: "doc.badge.plus")
                        .font(OuestTheme.Typography.body.weight(.semibold))
                        .foregroundStyle(OuestTheme.Colors.brandInk)
                        .frame(maxWidth: .infinity, minHeight: OuestTheme.Layout.controlHeight)
                        .background(
                            RoundedRectangle(cornerRadius: OuestTheme.Radius.md, style: .continuous)
                                .strokeBorder(OuestTheme.Colors.brandOutline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pressEffect()
            }

            if let pdfError {
                Label(pdfError, systemImage: "exclamationmark.circle")
                    .font(OuestTheme.Typography.caption)
                    .foregroundStyle(OuestTheme.Colors.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Booking confirmations, an agent's plan or a saved guide. Up to \(ImportPDF.maxFiles) PDFs, \(ImportPDF.maxTotalPages) pages and \(ImportPDF.maxTotalBytes / (1024 * 1024)) MB in total.")
                .font(OuestTheme.Typography.caption)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, OuestTheme.Spacing.xs)
    }

    private func attachPickedPDFs(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else {
            // Backing out of the picker is not an error worth showing.
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                reject(ImportPDF.Rejection.unreadable)
            }
            return
        }

        var attached = pdfs
        var firstRejection: Error?
        for url in urls {
            do {
                attached.append(try ImportPDF.load(from: url, alreadyAttached: attached))
            } catch {
                // Keep going: one bad file shouldn't drop the good ones picked with it.
                firstRejection = firstRejection ?? error
            }
        }

        if attached.count > pdfs.count { HapticFeedback.selection() }
        withAnimation(OuestTheme.Anim.quick) {
            pdfs = attached
            pdfError = nil
        }
        if let firstRejection { reject(firstRejection) }
    }

    private func reject(_ error: Error) {
        HapticFeedback.error()
        withAnimation(OuestTheme.Anim.quick) {
            pdfError = error.localizedDescription
        }
    }

    private func remove(_ pdf: ImportPDF) {
        HapticFeedback.light()
        withAnimation(OuestTheme.Anim.quick) {
            pdfs.removeAll { $0.id == pdf.id }
            pdfError = nil
        }
    }

    // MARK: - Import Button

    private var importButton: some View {
        OuestButton(
            title: existingDaysCount > 0 ? "Replace with imported itinerary" : "Import itinerary",
            isLoading: viewModel.isGeneratingAI
        ) {
            if AIConsent.hasConsented(authViewModel.currentUser?.id, for: consentPurpose) {
                runImport()
            } else {
                inputFocused = false
                showConsent = true
            }
        }
        .disabled(!canImport)
        .opacity(canImport ? 1 : 0.5)
        .fadeSlideIn(isVisible: appeared, delay: 0.15)
    }

    private func runImport() {
        Task {
            let success = await viewModel.importAIItinerary(inputText: trimmed, pdfs: pdfs)
            if success {
                dismiss()
            }
        }
    }

    private var existingDaysCount: Int {
        viewModel.days.count
    }

    private var fineprint: some View {
        VStack(spacing: OuestTheme.Spacing.xs) {
            if existingDaysCount > 0 {
                Label(
                    "This will replace your current \(existingDaysCount)-day itinerary.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(OuestTheme.Typography.caption)
                .foregroundStyle(OuestTheme.Colors.warning)
                .multilineTextAlignment(.center)
            }
            Text("If a link doesn't extract well, paste the caption text directly — it works just as well.")
                .font(OuestTheme.Typography.micro)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, OuestTheme.Spacing.lg)
        }
        .fadeSlideIn(isVisible: appeared, delay: 0.2)
    }

    // MARK: - Loading View

    private var loadingView: some View {
        AIProgressView(
            icon: "wand.and.stars",
            phases: [
                "Reading your input…",
                "Extracting itinerary details…",
                "Looking up locations…",
                "Building your day-by-day plan…",
                "Adding final touches…",
            ],
            // Claude reads every page of an attached PDF, so those imports
            // run well past the text-only window.
            estimatedDuration: pdfs.isEmpty ? 32 : 90,
            durationHint: pdfs.isEmpty ? AIProgressView.defaultDurationHint : "PDFs can take a minute or two"
        )
    }

    // MARK: - Helpers

    private func pasteFromClipboard() {
        guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else { return }
        HapticFeedback.selection()
        if inputText.isEmpty {
            inputText = pasted
        } else {
            inputText += "\n" + pasted
        }
    }

    private var aiErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.aiError != nil },
            set: { if !$0 { viewModel.aiError = nil } }
        )
    }
}

// MARK: - Attached PDF row

/// One attached PDF: first-page thumbnail, name, page count and size, with a
/// remove button.
private struct ImportPDFRow: View {
    let pdf: ImportPDF
    let onRemove: () -> Void

    @State private var thumbnail: UIImage?

    private var detail: String {
        let pages = pdf.pageCount == 1 ? "1 page" : "\(pdf.pageCount) pages"
        return "\(pages) · \(Int64(pdf.byteCount).formatted(.byteCount(style: .file)))"
    }

    var body: some View {
        HStack(spacing: OuestTheme.Spacing.md) {
            HStack(spacing: OuestTheme.Spacing.md) {
                preview
                VStack(alignment: .leading, spacing: OuestTheme.Spacing.xxs) {
                    Text(pdf.fileName)
                        .font(OuestTheme.Typography.body.weight(.semibold))
                        .foregroundStyle(OuestTheme.Colors.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(detail)
                        .font(OuestTheme.Typography.caption)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(OuestTheme.Icon.control)
                    .foregroundStyle(OuestTheme.Colors.textTertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(pdf.fileName)")
        }
        .padding(.leading, OuestTheme.Spacing.md)
        .padding(.vertical, OuestTheme.Spacing.sm)
        .background(OuestTheme.Colors.fill)
        .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md, style: .continuous))
        .task(id: pdf.id) {
            // Rendering the first page is cheap at this size and makes it
            // obvious which document was picked.
            thumbnail = PDFDocument(data: pdf.data)?
                .page(at: 0)?
                .thumbnail(of: CGSize(width: 72, height: 96), for: .mediaBox)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
                .frame(width: 36, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.sm, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: OuestTheme.Radius.sm, style: .continuous)
                        .strokeBorder(OuestTheme.Colors.border, lineWidth: 1)
                }
                .accessibilityHidden(true)
        } else {
            Image(systemName: "doc.richtext")
                .font(OuestTheme.Icon.control)
                .foregroundStyle(OuestTheme.Colors.brandInk)
                .frame(width: 36, height: 48)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Flowing Row (wraps source pills onto multiple lines)

/// Simple multi-line wrapping HStack that flows children left-to-right, wrapping
/// to the next row when they overflow the container width.
private struct FlowingRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        // SwiftUI's `Layout` could do this more cleanly, but a simple LazyVGrid
        // with adaptive minimum gives the same visual effect with no custom layout code.
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 110), spacing: 6)],
            alignment: .leading,
            spacing: 6
        ) {
            content()
        }
    }
}

#Preview {
    let trip = Trip(
        id: UUID(), createdBy: UUID(),
        title: "Lisbon", destination: "Lisbon, Portugal",
        startDate: Date(),
        endDate: Date().addingTimeInterval(4 * 86400),
        status: .planning, isPublic: false,
        createdAt: Date(), updatedAt: Date()
    )
    return AIImportView(
        trip: trip,
        viewModel: ItineraryViewModel(trip: trip)
    )
    .environment(AuthViewModel())
}
