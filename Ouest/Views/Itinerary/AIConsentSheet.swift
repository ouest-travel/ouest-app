import SwiftUI

// MARK: - AI Consent

/// Records whether a user has agreed to send trip details to Anthropic
/// before the first AI generate or import. App Store Guideline 5.1.2(i)
/// requires disclosing third-party AI sharing and getting explicit
/// permission first — a fineprint line alone doesn't count.
///
/// Stored per user per device in UserDefaults, so a second account on the
/// same phone is asked again.
enum AIConsent {
    /// What the AI is being asked to do. Each purpose sends different
    /// details, so agreeing to one is not agreeing to the other.
    enum Purpose {
        case itinerary
        /// An import with PDFs attached. A PDF is sent whole and can hold
        /// names, emails and booking details that the itinerary consent
        /// says we never send, so it is asked for on its own. It covers
        /// everything `.itinerary` does.
        case itineraryWithPDFs
        /// Place suggestions for a poll. Sends the group's combined
        /// interests, which the itinerary consent never mentioned.
        case placeSuggestions
    }

    private static func key(for userId: UUID, purpose: Purpose) -> String {
        switch purpose {
        case .itinerary: "aiConsentGranted.\(userId.uuidString.lowercased())"
        case .itineraryWithPDFs: "aiPDFImportConsentGranted.\(userId.uuidString.lowercased())"
        case .placeSuggestions: "aiSuggestionsConsentGranted.\(userId.uuidString.lowercased())"
        }
    }

    static func hasConsented(_ userId: UUID?, for purpose: Purpose = .itinerary) -> Bool {
        guard let userId else { return false }
        return UserDefaults.standard.bool(forKey: key(for: userId, purpose: purpose))
    }

    static func grant(_ userId: UUID?, for purpose: Purpose = .itinerary) {
        guard let userId else { return }
        UserDefaults.standard.set(true, forKey: key(for: userId, purpose: purpose))
        // The PDF sheet lists everything the itinerary sheet does, so
        // agreeing to it shouldn't be followed by a second, smaller ask.
        if purpose == .itineraryWithPDFs {
            UserDefaults.standard.set(true, forKey: key(for: userId, purpose: .itinerary))
        }
    }
}

extension View {
    /// Present the one-time AI consent sheet. `onAllow` runs after the user
    /// agrees, so the caller can continue the action they started.
    func aiConsentSheet(
        isPresented: Binding<Bool>,
        includesPastedText: Bool = false,
        purpose: AIConsent.Purpose = .itinerary,
        onAllow: @escaping () -> Void
    ) -> some View {
        sheet(isPresented: isPresented) {
            AIConsentSheet(includesPastedText: includesPastedText, purpose: purpose, onAllow: onAllow)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - Sheet

private struct AIConsentSheet: View {
    let includesPastedText: Bool
    var purpose: AIConsent.Purpose = .itinerary
    let onAllow: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AuthViewModel.self) private var authViewModel

    private static let privacyURL = URL(string: "https://links.ouest.travel/privacy")!

    private var title: String {
        switch purpose {
        case .itinerary, .itineraryWithPDFs: "Plan with AI"
        case .placeSuggestions: "Suggestions from AI"
        }
    }

    private var introduction: String {
        switch purpose {
        case .itinerary, .itineraryWithPDFs:
            "Ouest uses Claude, an AI model made by Anthropic, to draft itineraries. To do that, we send Anthropic some details about you and this trip."
        case .placeSuggestions:
            "When shared trips don't have enough places, Ouest asks Claude, an AI model made by Anthropic, for more. To do that, we send Anthropic some details about this trip and your group."
        }
    }

    private var assurance: String {
        switch purpose {
        case .itinerary:
            "We never send your email, photos, expenses or journal. Anthropic processes these details only to generate your itinerary."
        case .itineraryWithPDFs:
            "Your PDFs are sent as they are, so anything written in them goes too. Apart from that, we never send your email, photos, expenses or journal. Anthropic processes these details only to generate your itinerary, and Ouest doesn't keep the PDFs."
        case .placeSuggestions:
            "We never send anyone's name, email, photos, expenses or journal. Anthropic processes these details only to suggest places."
        }
    }

    private var sharedItems: [(symbol: String, text: String)] {
        if purpose == .placeSuggestions {
            return [
                ("mappin.and.ellipse", "Where this trip is going and the month it starts"),
                ("magnifyingglass", "The kind of place you're looking for"),
                ("person.2", "How many people are in your group, and how many of them chose each travel interest. No names."),
                ("checklist", "The places already in this poll, so they aren't suggested again"),
            ]
        }
        var items: [(String, String)] = [
            ("mappin.and.ellipse", "Destination, dates, title and description of this trip"),
            ("person.2", "Group size, budget and currency"),
            ("sparkles", "The vibes you pick, your travel interests and nationality"),
            ("clock.arrow.circlepath", "Destinations and activities from your recent trips"),
        ]
        if includesPastedText {
            items.append(("doc.on.clipboard", "The text or link you paste to import"))
        }
        if purpose == .itineraryWithPDFs {
            items.append(("doc.richtext", "The PDFs you attach, in full, with their file names. Booking documents often include names, emails and reference numbers."))
        }
        return items
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OuestTheme.Layout.sectionGap) {
                    VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
                        Image(systemName: "sparkles")
                            .font(OuestTheme.Icon.feature)
                            .foregroundStyle(OuestTheme.Colors.brandInk)
                            .accessibilityHidden(true)
                        Text(title)
                            .font(OuestTheme.Typography.screenTitle)
                            .foregroundStyle(OuestTheme.Colors.textPrimary)
                        Text(introduction)
                            .font(OuestTheme.Typography.body)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                    }

                    VStack(alignment: .leading, spacing: OuestTheme.Spacing.md) {
                        Text("What we send")
                            .font(OuestTheme.Typography.sectionTitle)
                            .foregroundStyle(OuestTheme.Colors.textPrimary)
                        ForEach(sharedItems, id: \.text) { item in
                            Label {
                                Text(item.text)
                                    .font(OuestTheme.Typography.body)
                                    .foregroundStyle(OuestTheme.Colors.textPrimary)
                            } icon: {
                                Image(systemName: item.symbol)
                                    .font(OuestTheme.Icon.inline)
                                    .foregroundStyle(OuestTheme.Colors.brandInk)
                            }
                        }
                    }
                    .padding(OuestTheme.Layout.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OuestTheme.Colors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.lg, style: .continuous))
                    .ouestElevation(.sm)

                    VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
                        Text(assurance)
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                        Link("Read our privacy policy", destination: Self.privacyURL)
                            .font(OuestTheme.Typography.caption.weight(.semibold))
                            .foregroundStyle(OuestTheme.Colors.brandInk)
                    }

                    VStack(spacing: OuestTheme.Spacing.md) {
                        OuestButton(title: "Allow and continue") {
                            AIConsent.grant(authViewModel.currentUser?.id, for: purpose)
                            dismiss()
                            onAllow()
                        }
                        Button("Not now") { dismiss() }
                            .font(OuestTheme.Typography.body.weight(.semibold))
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, OuestTheme.Layout.pageGutter)
                .padding(.vertical, OuestTheme.Spacing.xxl)
            }
            .background(OuestTheme.Colors.background)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    Color.clear
        .aiConsentSheet(isPresented: .constant(true), includesPastedText: true) { }
        .environment(AuthViewModel())
}

#Preview("Import with PDFs") {
    Color.clear
        .aiConsentSheet(isPresented: .constant(true), includesPastedText: true, purpose: .itineraryWithPDFs) { }
        .environment(AuthViewModel())
}

#Preview("Place suggestions") {
    Color.clear
        .aiConsentSheet(isPresented: .constant(true), purpose: .placeSuggestions) { }
        .environment(AuthViewModel())
}
