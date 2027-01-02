import SwiftUI

struct ShareTripSheet: View {
    let trip: Trip
    @State private var viewModel = TripDetailViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var selectedRole: MemberRole = .viewer
    @State private var copied = false
    @State private var codeCopied = false
    @State private var contentAppeared = false
    @State private var sticker: UIImage?
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: OuestTheme.Spacing.xxl) {
                    // QR Code + Invite Link
                    inviteSection
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0.05)

                    // Role Picker
                    roleSection
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0.1)

                    // Public social posts — never carry the invite link
                    socialSection
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0.12)

                    // Share Actions
                    shareActions
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0.15)

                    // Active Invites
                    if !viewModel.invites.isEmpty {
                        activeInvitesSection
                            .fadeSlideIn(isVisible: contentAppeared, delay: 0.2)
                    }
                }
                .padding(.horizontal, OuestTheme.Spacing.xl)
                .padding(.vertical, OuestTheme.Spacing.lg)
            }
            .navigationTitle("Share Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task { sticker = await TripSticker.render(trip) }
            .task {
                await viewModel.prepareForSharing(trip: trip)
                await viewModel.fetchInvites()
                // Auto-generate an invite if none exist
                if viewModel.activeInvite == nil {
                    await viewModel.generateInvite(role: selectedRole)
                } else if let active = viewModel.activeInvite {
                    selectedRole = active.role
                }
                withAnimation(OuestTheme.Anim.smooth) {
                    contentAppeared = true
                }
            }
        }
    }

    // MARK: - Invite Section (QR + Link)

    private var inviteSection: some View {
        VStack(spacing: OuestTheme.Spacing.lg) {
            if let invite = viewModel.activeInvite {
                // QR Code
                QRCodeView(content: invite.inviteURL.absoluteString)

                // Invite link with copy
                inviteLinkRow(invite)

                // Raw 8-char code with copy — companion to "Join with Code",
                // for sharing in person / on a call / when the URL preview
                // gets stripped by a messaging app.
                inviteCodeRow(invite)
            } else if viewModel.isGeneratingInvite {
                ProgressView()
                    .frame(height: 200)
            } else {
                // No active invite — prompt to generate
                VStack(spacing: OuestTheme.Spacing.md) {
                    Image(systemName: "link.badge.plus")
                        .font(.largeTitle)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)

                    Text("No active invite link")
                        .font(OuestTheme.Typography.body)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)

                    Button {
                        HapticFeedback.light()
                        Task { await viewModel.generateInvite(role: selectedRole) }
                    } label: {
                        Text("Generate Link")
                            .font(OuestTheme.Typography.sectionTitle)
                            .foregroundStyle(.white)
                            .padding(.horizontal, OuestTheme.Spacing.xxl)
                            .padding(.vertical, OuestTheme.Spacing.md)
                            .background(OuestTheme.Colors.brand)
                            .clipShape(Capsule())
                    }
                }
                .frame(height: 200)
            }

            if let error = viewModel.inviteError {
                Text(error)
                    .font(OuestTheme.Typography.caption)
                    .foregroundStyle(OuestTheme.Colors.error)
            }
        }
    }

    private func inviteLinkRow(_ invite: TripInvite) -> some View {
        Button {
            UIPasteboard.general.string = invite.inviteURL.absoluteString
            HapticFeedback.success()
            withAnimation(OuestTheme.Anim.quick) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                withAnimation(OuestTheme.Anim.quick) { copied = false }
            }
        } label: {
            HStack(spacing: OuestTheme.Spacing.md) {
                Image(systemName: "link")
                    .font(.subheadline)
                    .foregroundStyle(OuestTheme.Colors.brand)

                Text(invite.inviteURL.absoluteString)
                    .font(OuestTheme.Typography.caption)
                    .foregroundStyle(OuestTheme.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.subheadline)
                    .foregroundStyle(copied ? OuestTheme.Colors.success : OuestTheme.Colors.brand)
            }
            .padding(OuestTheme.Spacing.md)
            .background(OuestTheme.Colors.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
        }
        .buttonStyle(.plain)
    }

    /// Displays the raw 8-character invite code in large monospaced text,
    /// with tap-to-copy. Mirrors `inviteLinkRow`'s layout so the two share
    /// surfaces read as a matched pair.
    private func inviteCodeRow(_ invite: TripInvite) -> some View {
        Button {
            UIPasteboard.general.string = invite.code
            HapticFeedback.success()
            withAnimation(OuestTheme.Anim.quick) { codeCopied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                withAnimation(OuestTheme.Anim.quick) { codeCopied = false }
            }
        } label: {
            HStack(spacing: OuestTheme.Spacing.md) {
                Image(systemName: "number")
                    .font(.subheadline)
                    .foregroundStyle(OuestTheme.Colors.brand)

                Text(invite.code)
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .foregroundStyle(OuestTheme.Colors.textPrimary)
                    .kerning(2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer()

                Image(systemName: codeCopied ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.subheadline)
                    .foregroundStyle(codeCopied ? OuestTheme.Colors.success : OuestTheme.Colors.brand)
            }
            .padding(OuestTheme.Spacing.md)
            .background(OuestTheme.Colors.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Invite code \(invite.code). Tap to copy.")
    }

    // MARK: - Role Picker

    private var roleSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
            Text("Invite as")
                .font(OuestTheme.Typography.sectionTitle)

            Picker("Role", selection: $selectedRole) {
                Text("Viewer").tag(MemberRole.viewer)
                Text("Editor").tag(MemberRole.editor)
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedRole) { _, newRole in
                // Check if activeInvite matches, otherwise generate a new one
                if viewModel.activeInvite?.role != newRole {
                    // Try to find an existing valid invite with this role
                    if let existing = viewModel.invites.first(where: { $0.isValid && $0.role == newRole }) {
                        viewModel.activeInvite = existing
                    } else {
                        Task { await viewModel.generateInvite(role: newRole) }
                    }
                }
            }
        }
    }

    // MARK: - Social

    private var socialSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
            Text("Show off your trip")
                .font(OuestTheme.Typography.sectionTitle)

            HStack(spacing: OuestTheme.Spacing.md) {
                if let sticker {
                    if SocialShare.canShareStory {
                        Button {
                            HapticFeedback.light()
                            SocialShare.shareStory(sticker)
                        } label: {
                            socialLabel("Instagram Story", icon: "camera")
                        }
                    } else {
                        // No Instagram (or no Meta app ID yet): hand the
                        // sticker to the system share sheet instead.
                        ShareLink(
                            item: Image(uiImage: sticker),
                            preview: SharePreview(trip.title, image: Image(uiImage: sticker))
                        ) {
                            socialLabel("Trip card", icon: "photo")
                        }
                    }
                }

                Button {
                    HapticFeedback.light()
                    openURL(SocialShare.postURL(for: trip))
                } label: {
                    socialLabel("Post on X", icon: "text.bubble")
                }
            }
            .buttonStyle(.plain)

            Text("These share your trip’s name, place and dates. They don’t include the invite link.")
                .font(OuestTheme.Typography.micro)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
        }
    }

    private func socialLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(OuestTheme.Typography.caption)
            .fontWeight(.semibold)
            .foregroundStyle(OuestTheme.Colors.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, OuestTheme.Spacing.xs)
            .background(OuestTheme.Colors.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
    }

    // MARK: - Share Actions

    private var shareActions: some View {
        VStack(spacing: OuestTheme.Spacing.md) {
            if let invite = viewModel.activeInvite {
                ShareLink(
                    item: invite.shareText,
                    subject: Text(trip.title),
                    message: Text("Join my trip on Ouest!")
                ) {
                    HStack {
                        Image(systemName: "square.and.arrow.up")
                        Text("Share to…")
                    }
                    .font(OuestTheme.Typography.sectionTitle)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, OuestTheme.Spacing.md)
                    .background(OuestTheme.Colors.brand)
                    .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
                }
            }
        }
    }

    // MARK: - Active Invites List

    private var activeInvitesSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.md) {
            Text("Active Invites")
                .font(OuestTheme.Typography.sectionTitle)

            ForEach(viewModel.invites.filter { $0.isActive }) { invite in
                HStack(spacing: OuestTheme.Spacing.md) {
                    VStack(alignment: .leading, spacing: OuestTheme.Spacing.xxs) {
                        Text(invite.code)
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.medium)
                            .foregroundStyle(OuestTheme.Colors.textPrimary)

                        HStack(spacing: OuestTheme.Spacing.sm) {
                            // Role badge
                            Text(invite.role.label)
                                .font(OuestTheme.Typography.micro)
                                .foregroundStyle(OuestTheme.Colors.textSecondary)

                            if invite.maxUses > 0 {
                                Text("· \(invite.useCount)/\(invite.maxUses) uses")
                                    .font(OuestTheme.Typography.micro)
                                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                            } else if invite.useCount > 0 {
                                Text("· \(invite.useCount) joined")
                                    .font(OuestTheme.Typography.micro)
                                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                            }
                        }
                    }

                    Spacer()

                    // Revoke button
                    Button {
                        HapticFeedback.light()
                        Task { await viewModel.revokeInvite(invite) }
                    } label: {
                        Text("Revoke")
                            .font(OuestTheme.Typography.micro)
                            .fontWeight(.semibold)
                            .foregroundStyle(OuestTheme.Colors.error)
                            .padding(.horizontal, OuestTheme.Spacing.md)
                            .padding(.vertical, OuestTheme.Spacing.xs)
                            .background(OuestTheme.Colors.error.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
                .padding(OuestTheme.Spacing.md)
                .background(OuestTheme.Colors.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.sm))
            }
        }
    }
}

// MARK: - Social sharing

enum SocialShare {
    static let appStoreURL = URL(string: "https://apps.apple.com/app/id6759875932")!

    /// A prefilled X post. Deliberately built from the trip's public-safe
    /// details only: an invite link would let any reader join the trip.
    static func postURL(for trip: Trip) -> URL {
        var text = "Planning \(trip.title) in \(trip.destination)"
        if let dates = trip.dateRangeText { text += ", \(dates)" }
        text += " with Ouest ✈️"

        var components = URLComponents(string: "https://x.com/intent/post")!
        components.queryItems = [
            URLQueryItem(name: "text", value: text),
            URLQueryItem(name: "url", value: appStoreURL.absoluteString)
        ]
        return components.url!
    }

    /// Meta requires an app ID for Stories sharing. Set `META_APP_ID` in the
    /// xcconfig files; it is a public identifier, not a secret.
    private static var metaAppID: String? {
        let id = Bundle.main.object(forInfoDictionaryKey: "META_APP_ID") as? String
        return (id?.isEmpty ?? true) ? nil : id
    }

    private static var storyURL: URL? {
        metaAppID.flatMap { URL(string: "instagram-stories://share?source_application=\($0)") }
    }

    @MainActor static var canShareStory: Bool {
        storyURL.map(UIApplication.shared.canOpenURL) ?? false
    }

    /// Opens Instagram's story composer with the card as a movable sticker.
    @MainActor static func shareStory(_ sticker: UIImage) {
        guard let url = storyURL, let png = sticker.pngData() else { return }
        UIPasteboard.general.setItems(
            [[
                "com.instagram.sharedSticker.stickerImage": png,
                "com.instagram.sharedSticker.backgroundTopColor": "#1D4ED8",
                "com.instagram.sharedSticker.backgroundBottomColor": "#0F172A"
            ]],
            options: [.expirationDate: Date().addingTimeInterval(300)]
        )
        UIApplication.shared.open(url)
    }
}

/// The trip card rendered to an image, with transparent corners so it sits on
/// a story like a sticker.
struct TripSticker: View {
    let trip: Trip
    let cover: UIImage?

    static func render(_ trip: Trip) async -> UIImage? {
        var cover: UIImage?
        if let string = trip.coverImageUrl, let url = URL(string: string),
           let (data, _) = try? await URLSession.shared.data(from: url) {
            cover = UIImage(data: data)
        }
        let renderer = ImageRenderer(content: TripSticker(trip: trip, cover: cover))
        renderer.scale = 3
        return renderer.uiImage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                } else {
                    LinearGradient(
                        colors: OuestTheme.Colors.tripGradients[0],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .boundedFill(height: 220)

            VStack(alignment: .leading, spacing: OuestTheme.Spacing.xs) {
                Text(trip.title)
                    .font(OuestTheme.Typography.screenTitle)
                    .lineLimit(2)
                Label(trip.destination, systemImage: "mappin.circle.fill")
                if let dates = trip.dateRangeText {
                    Label(dates, systemImage: "calendar")
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("Ouest")
                        .font(OuestTheme.Typography.sectionTitle)
                        .foregroundStyle(OuestTheme.Colors.brand)
                    Spacer()
                    // Unsplash terms: keep the photographer credit with the photo.
                    if trip.hasStockCover, cover != nil, let name = trip.coverAttribution {
                        Text("Photo: \(name) / Unsplash")
                            .font(OuestTheme.Typography.micro)
                            .foregroundStyle(.gray)
                    }
                }
                .padding(.top, OuestTheme.Spacing.sm)
            }
            .font(OuestTheme.Typography.caption)
            .foregroundStyle(.black)
            .padding(OuestTheme.Spacing.lg)
        }
        .frame(width: 320)
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.lg))
    }
}

// MARK: - QR Code View

struct QRCodeView: View {
    let content: String
    var size: CGFloat = 200

    var body: some View {
        Group {
            if let image = QRCodeGenerator.generate(from: content, size: size) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "qrcode")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                    .frame(width: size, height: size)
            }
        }
        .padding(OuestTheme.Spacing.lg)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.lg))
        .ouestElevation(.md)
    }
}

#Preview {
    let json = """
    {"id":"11111111-1111-1111-1111-111111111111","created_by":"22222222-2222-2222-2222-222222222222","title":"Paris Trip","destination":"Paris, France","status":"planning","is_public":false}
    """.data(using: .utf8)!
    let trip = try! JSONDecoder().decode(Trip.self, from: json)
    ShareTripSheet(trip: trip)
}
