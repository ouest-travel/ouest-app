import SwiftUI

struct TripDetailView: View {
    let tripId: UUID

    /// Source id + namespace for the iOS 18 zoom transition from the card.
    /// Both optional so callers that don't opt into the transition (or
    /// previews) keep working — `.zoomDestination` is a no-op on nil.
    var zoomSourceId: UUID? = nil
    var zoomNamespace: Namespace.ID? = nil

    @Environment(AuthViewModel.self) private var authViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel = TripDetailViewModel()
    @State private var showEditTrip = false
    @State private var showMembers = false
    @State private var showShareSheet = false
    @State private var showDeleteConfirmation = false
    @State private var showLeaveConfirmation = false
    @State private var contentAppeared = false
    @State private var toast: OuestToast?

    var body: some View {
        Group {
            if viewModel.isLoading {
                loadingSkeleton
            } else if let trip = viewModel.trip {
                tripContent(trip)
            } else if let failure = viewModel.failure {
                OuestErrorState(
                    error: failure,
                    context: "this trip",
                    detail: viewModel.failureDetail,
                    onRecover: { Task { await viewModel.loadTrip(id: tripId) } }
                )
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ProfileDestination.self) { dest in
            UserProfileView(userId: dest.userId)
        }
        .zoomDestination(id: zoomSourceId, in: zoomNamespace)
        .ouestToast($toast)
        .task {
            await viewModel.loadTrip(id: tripId)
            withAnimation(OuestTheme.Anim.smooth) {
                contentAppeared = true
            }
        }
    }

    private func deleteTrip() async {
        do {
            try await TripService.deleteTrip(id: tripId)
            HapticFeedback.success()
            dismiss()
        } catch {
            HapticFeedback.error()
            toast = .failure("Couldn't delete this trip. Try again in a moment.")
        }
    }

    // MARK: - Loading Skeleton

    private var loadingSkeleton: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Hero skeleton
                RoundedRectangle(cornerRadius: 0)
                    .fill(OuestTheme.Colors.surfaceSecondary)
                    .frame(height: 260)
                    .shimmerEffect()

                // Info bar skeleton
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { _ in
                        SkeletonView(width: 60, height: 12)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, OuestTheme.Spacing.md)

                // Action buttons skeleton
                HStack(spacing: OuestTheme.Spacing.md) {
                    ForEach(0..<5, id: \.self) { _ in
                        VStack(spacing: OuestTheme.Spacing.sm) {
                            SkeletonView(height: 48, radius: OuestTheme.Radius.md)
                                .frame(width: 48)
                            SkeletonView(width: 40, height: 10)
                        }
                    }
                }
                .padding(.horizontal, OuestTheme.Spacing.xl)
                .padding(.vertical, OuestTheme.Spacing.lg)

                // Description skeleton
                VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
                    SkeletonView(width: 60, height: 14)
                    SkeletonView(height: 12)
                    SkeletonView(width: 200, height: 12)
                }
                .padding(.horizontal, OuestTheme.Spacing.xl)
                .padding(.vertical, OuestTheme.Spacing.md)
            }
        }
    }

    // MARK: - Trip Content

    private func tripContent(_ trip: Trip) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                // Hero Cover
                coverHeader(trip)

                // Quick Info Bar
                quickInfoBar(trip)
                    .fadeSlideIn(isVisible: contentAppeared, delay: 0.05)

                // Action Buttons (always visible; child views handle read-only)
                actionButtons(trip)
                    .fadeSlideIn(isVisible: contentAppeared, delay: 0.1)

                // Description
                if let desc = trip.description, !desc.isEmpty {
                    descriptionSection(desc)
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0.15)
                }

                // Weather (10-day forecast — hides itself when the trip has
                // no dates, is more than 10 days out, or has already ended)
                WeatherSection(viewModel: viewModel)
                    .fadeSlideIn(isVisible: contentAppeared, delay: 0.18)

                // Members Preview
                membersPreview
                    .fadeSlideIn(isVisible: contentAppeared, delay: 0.2)

                // Placeholder sections for future phases
                futureSections(trip)
                    .fadeSlideIn(isVisible: contentAppeared, delay: 0.25)
            }
        }
        .toolbar {
            if let role = viewModel.myRole {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if role.canEdit {
                            Button {
                                showShareSheet = true
                            } label: {
                                Label("Share Trip", systemImage: "square.and.arrow.up")
                            }

                            Button {
                                showEditTrip = true
                            } label: {
                                Label("Edit Trip", systemImage: "pencil")
                            }

                            Button {
                                showMembers = true
                            } label: {
                                Label("Manage Members", systemImage: "person.2")
                            }

                            Divider()
                        }

                        if role.canLeave {
                            Button(role: .destructive) {
                                showLeaveConfirmation = true
                            } label: {
                                Label("Leave Trip", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        } else {
                            Button(role: .destructive) {
                                showDeleteConfirmation = true
                            } label: {
                                Label("Delete Trip", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Trip options")
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let trip = viewModel.trip {
                ShareTripSheet(trip: trip)
            }
        }
        .sheet(isPresented: $showEditTrip) {
            EditTripView(viewModel: viewModel)
        }
        .sheet(isPresented: $showMembers) {
            TripMembersView(viewModel: viewModel)
        }
        .alert("Delete Trip", isPresented: $showDeleteConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task { await deleteTrip() }
            }
        } message: {
            Text("This will permanently delete \"\(trip.title)\" and all its data. This cannot be undone.")
        }
        .alert("Leave Trip", isPresented: $showLeaveConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Leave", role: .destructive) {
                Task {
                    if await viewModel.leaveTrip() {
                        HapticFeedback.success()
                        dismiss()
                    } else {
                        HapticFeedback.error()
                        toast = .failure("Couldn't leave the trip. Try again.")
                    }
                }
            }
        } message: {
            Text("\"\(trip.title)\" will be removed from your trips. Anything you added stays with the group, and you'll need an invite to come back.")
        }
    }

    // MARK: - Cover Header

    private func coverHeader(_ trip: Trip) -> some View {
        Group {
            if let urlString = trip.coverImageUrl, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                            .transition(.opacity)
                    case .failure:
                        gradientPlaceholder(trip)
                    case .empty:
                        gradientPlaceholder(trip)
                            .shimmerEffect()
                    @unknown default:
                        gradientPlaceholder(trip)
                    }
                }
            } else {
                gradientPlaceholder(trip)
            }
        }
        .boundedFill(height: 260)
        .overlay {
            // Gradient overlay
            LinearGradient(
                colors: [.clear, OuestTheme.Colors.deepNavy.opacity(0.75)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .overlay(alignment: .bottomLeading) {
            HStack(alignment: .bottom, spacing: OuestTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OuestTheme.Spacing.xs) {
                    Text(trip.title)
                        .font(.title)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)

                    HStack(spacing: OuestTheme.Spacing.xs) {
                        Image(systemName: "mappin.circle.fill")
                        Text(trip.destination)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                }

                // Sharing the HStack (rather than a second ZStack corner)
                // lets a long title wrap instead of running under the credit.
                if trip.hasStockCover {
                    Spacer(minLength: 0)
                    coverAttribution(trip)
                }
            }
            .padding(OuestTheme.Spacing.xl)
        }
    }

    /// Unsplash API terms: credit the photographer and Unsplash, both linked.
    /// Markdown links keep it one tappable `Text`; the tint keeps them white.
    private func coverAttribution(_ trip: Trip) -> some View {
        let name = trip.coverAttribution ?? "Unsplash"
        let link = trip.coverAttributionUrl ?? "https://unsplash.com?utm_source=ouest&utm_medium=referral"
        let markdown = "Photo by [\(name)](\(link)) on [Unsplash](https://unsplash.com?utm_source=ouest&utm_medium=referral)"
        let text = (try? AttributedString(markdown: markdown)).map(Text.init) ?? Text("Photo via Unsplash")

        return text
            .font(OuestTheme.Typography.micro)
            .tint(.white)
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(2)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 140, alignment: .trailing)
            .accessibilityLabel("Photo by \(name) on Unsplash")
    }

    private func gradientPlaceholder(_ trip: Trip) -> some View {
        let colors = OuestTheme.Colors.tripGradient(for: trip.destination)

        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                Image(systemName: "airplane")
                    .font(.system(size: OuestTheme.Icon.hero))
                    .foregroundStyle(.white.opacity(0.2))
            }
    }

    // MARK: - Quick Info Bar

    private func quickInfoBar(_ trip: Trip) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OuestTheme.Spacing.sm) {
                if let dates = trip.dateRangeText {
                    infoChip(icon: "calendar", value: dates)
                }
                if let days = trip.durationDays {
                    infoChip(icon: "clock", value: "\(days) day\(days == 1 ? "" : "s")")
                }
                if let formatted = trip.formattedBudget {
                    infoChip(icon: "dollarsign.circle", value: formatted)
                }
                infoChip(icon: "person.2", value: "\(viewModel.members.count)")
                infoChip(icon: trip.status.icon, value: trip.status.label)
            }
            .padding(.horizontal, OuestTheme.Spacing.lg)
        }
        .padding(.vertical, OuestTheme.Spacing.md)
    }

    private func infoChip(icon: String, value: String) -> some View {
        HStack(spacing: OuestTheme.Spacing.xs) {
            Image(systemName: icon)
                .font(.caption2)
            Text(value)
                .font(OuestTheme.Typography.caption)
                .fontWeight(.medium)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, OuestTheme.Spacing.md)
        .padding(.vertical, OuestTheme.Spacing.xs)
        .background(OuestTheme.Colors.brand.opacity(0.85))
        .clipShape(Capsule())
    }

    // MARK: - Action Buttons

    private func actionButtons(_ trip: Trip) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OuestTheme.Spacing.md) {
                // Itinerary
                NavigationLink {
                    ItineraryView(trip: trip, canEdit: viewModel.canEdit)
                } label: {
                    actionButtonLabel("Itinerary", icon: "list.bullet.clipboard", color: .blue, index: 0)
                }
                .buttonStyle(ScaledButtonStyle(scale: 0.92))

                // Expenses — the group's own, unless the owner chose to
                // show them on a public trip (RLS enforces the same rule).
                if viewModel.isMember || trip.sharesExpenses {
                    NavigationLink {
                        ExpensesView(trip: trip, canEdit: viewModel.canEdit)
                    } label: {
                        actionButtonLabel("Expenses", icon: "creditcard", color: .green, index: 1)
                    }
                    .buttonStyle(ScaledButtonStyle(scale: 0.92))
                }

                // Entry Requirements (already read-only)
                NavigationLink {
                    EntryRequirementsView(trip: trip)
                        .environment(authViewModel)
                } label: {
                    actionButtonLabel("Entry Reqs", icon: "doc.text.magnifyingglass", color: .red, index: 2)
                }
                .buttonStyle(ScaledButtonStyle(scale: 0.92))

                // Journal
                NavigationLink {
                    JournalView(trip: trip, canEdit: viewModel.canEdit)
                } label: {
                    actionButtonLabel("Journal", icon: "book", color: .purple, index: 3)
                }
                .buttonStyle(ScaledButtonStyle(scale: 0.92))

                // Polls — stays on isMember: `canEdit` also gates voting in
                // PollCardView, and RLS lets every member vote. Only poll
                // creation is owner/editor; see PollsView.
                NavigationLink {
                    PollsView(trip: trip, canEdit: viewModel.isMember)
                } label: {
                    actionButtonLabel("Polls", icon: "chart.bar", color: .orange, index: 4)
                }
                .buttonStyle(ScaledButtonStyle(scale: 0.92))

                // Gallery
                NavigationLink {
                    TripGalleryView(trip: trip, canEdit: viewModel.isMember)
                        .environment(authViewModel)
                } label: {
                    actionButtonLabel("Gallery", icon: "photo.on.rectangle.angled", color: .pink, index: 5)
                }
                .buttonStyle(ScaledButtonStyle(scale: 0.92))

                // Packing — the group's own list, never shown on public trips.
                if viewModel.isMember {
                    NavigationLink {
                        PackingListView(trip: trip, canEdit: viewModel.isMember)
                    } label: {
                        actionButtonLabel("Packing", icon: "checklist", color: .cyan, index: 6)
                    }
                    .buttonStyle(ScaledButtonStyle(scale: 0.92))
                }

                actionButtonLabel("Chat", icon: "bubble.left.and.bubble.right", color: .teal, index: 7)
            }
            .padding(.horizontal, OuestTheme.Spacing.xl)
            .padding(.vertical, OuestTheme.Spacing.lg)
        }
    }

    private func actionButtonLabel(_ label: String, icon: String, color: Color, index: Int) -> some View {
        VStack(spacing: OuestTheme.Spacing.sm) {
            Image(systemName: icon)
                .font(.title3)
                .frame(width: 48, height: 48)
                .background(color.opacity(0.12))
                .foregroundStyle(color)
                .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
                .ouestElevation(.sm)

            Text(label)
                .font(OuestTheme.Typography.micro)
                .fontWeight(.medium)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
        }
        .bouncyAppear(isVisible: contentAppeared, delay: 0.15 + Double(index) * 0.05)
    }

    // MARK: - Description

    private func descriptionSection(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
            HStack(spacing: OuestTheme.Spacing.sm) {
                Image(systemName: "text.alignleft")
                    .font(.subheadline)
                    .foregroundStyle(OuestTheme.Colors.brand)
                Text("About")
                    .font(OuestTheme.Typography.sectionTitle)
            }

            Text(text)
                .font(.subheadline)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, OuestTheme.Spacing.xl)
        .padding(.vertical, OuestTheme.Spacing.md)
    }

    // MARK: - Members Preview

    private var membersPreview: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.md) {
            HStack {
                HStack(spacing: OuestTheme.Spacing.sm) {
                    Image(systemName: "person.2.fill")
                        .font(.subheadline)
                        .foregroundStyle(OuestTheme.Colors.brand)
                    Text("Travelers")
                        .font(OuestTheme.Typography.sectionTitle)
                }
                Spacer()
                if viewModel.isMember {
                    Button {
                        HapticFeedback.light()
                        showMembers = true
                    } label: {
                        Text("See All")
                            .font(.subheadline)
                            .foregroundStyle(OuestTheme.Colors.brand)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: OuestTheme.Spacing.md) {
                    ForEach(Array(viewModel.members.enumerated()), id: \.element.id) { index, member in
                        NavigationLink(value: ProfileDestination(userId: member.userId)) {
                            VStack(spacing: OuestTheme.Spacing.xs) {
                                AvatarView(url: member.profile?.avatarUrl, size: 48)
                                    .ouestElevation(.sm)
                                Text(member.profile?.fullName?.components(separatedBy: " ").first ?? "?")
                                    .font(OuestTheme.Typography.micro)
                                    .foregroundStyle(OuestTheme.Colors.textPrimary)
                                    .lineLimit(1)
                                if member.role == .owner {
                                    Image(systemName: "crown.fill")
                                        .font(.caption2) // was 8pt — below SF Symbol legibility
                                        .foregroundStyle(.orange)
                                }
                            }
                            .frame(width: 56)
                        }
                        .buttonStyle(.plain)
                        .bouncyAppear(isVisible: contentAppeared, delay: 0.25 + Double(index) * 0.06)
                    }
                }
            }
        }
        .padding(.horizontal, OuestTheme.Spacing.xl)
        .padding(.vertical, OuestTheme.Spacing.md)
    }

    // MARK: - Future Sections (placeholders for later phases)

    private func futureSections(_ trip: Trip) -> some View {
        VStack(spacing: OuestTheme.Spacing.lg) {
            Divider().padding(.horizontal, OuestTheme.Spacing.xl)

            HStack(spacing: OuestTheme.Spacing.sm) {
                Image(systemName: "sparkles")
                    .foregroundStyle(OuestTheme.Colors.brand)
                    .symbolEffect(.pulse)
                Text("Chat and more coming soon")
                    .font(OuestTheme.Typography.caption)
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
            }
            .padding(.horizontal, OuestTheme.Spacing.xl)
            .padding(.bottom, 40)
        }
    }
}

#Preview {
    NavigationStack {
        TripDetailView(tripId: UUID())
            .environment(AuthViewModel())
    }
}
