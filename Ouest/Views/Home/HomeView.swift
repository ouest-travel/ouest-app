import SwiftUI

struct HomeView: View {
    @Environment(AuthViewModel.self) private var authViewModel
    @State private var viewModel = TripsViewModel()
    @State private var showCreateTrip = false
    @State private var gettingStarted: GettingStarted?
    @State private var openedTripId: UUID?
    @State private var openedStep: OpenedStep?
    @State private var showEditProfile = false
    @AppStorage("hideGettingStarted") private var hideGettingStarted = false
    @State private var showJoinWithCode = false
    @State private var cardsAppeared = false

    // Context menu state
    @State private var tripToDelete: Trip?
    @State private var tripToLeave: Trip?
    @State private var tripToEdit: Trip?
    @State private var tripToShare: Trip?
    @State private var showPastTrips = false

    // Share prompt state
    @State private var dismissedSharePrompts: Set<UUID> = []
    @State private var isSharingTrip = false
    @State private var toast: OuestToast?

    /// Shared namespace for the card → detail zoom transition (iOS 18+).
    /// Each `TripCardView` cover marks itself as a source keyed by trip.id,
    /// and the pushed `TripDetailView` uses the same id to grow into place.
    @Namespace private var tripCovers

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading {
                    skeletonLoadingView
                } else if let failure = viewModel.failure, viewModel.trips.isEmpty {
                    OuestErrorState(
                        error: failure,
                        context: "your trips",
                        detail: viewModel.failureDetail,
                        onRecover: { Task { await viewModel.fetchTrips() } }
                    )
                } else if viewModel.trips.isEmpty {
                    emptyStateView
                } else {
                    tripListView
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $openedTripId) { tripId in
                TripDetailView(tripId: tripId)
                    .environment(authViewModel)
            }
            .navigationDestination(item: $openedStep) { step in
                if let trip = viewModel.trips.first(where: { $0.id == step.tripId }) {
                    if step.isPolls {
                        PollsView(trip: trip)
                    } else {
                        PackingListView(trip: trip)
                    }
                }
            }
            // Also re-runs on each return to Home, which picks up new plans and costs.
            .task(id: gettingStartedKey) { await loadGettingStarted() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            HapticFeedback.light()
                            showCreateTrip = true
                        } label: {
                            Label("Create New Trip", systemImage: "plus.circle")
                        }

                        Button {
                            HapticFeedback.light()
                            showJoinWithCode = true
                        } label: {
                            Label("Join With Code", systemImage: "ticket")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                            .foregroundStyle(OuestTheme.Colors.brand)
                    }
                }
            }
            .refreshable {
                // Cards stay in place; pull-to-refresh shouldn't replay the
                // full entrance animation.
                await viewModel.fetchTrips()
            }
            .onReceive(NotificationCenter.default.publisher(for: .tripJoined)) { _ in
                Task { await viewModel.fetchTrips() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .tripLeft)) { _ in
                Task { await viewModel.fetchTrips() }
            }
            .ouestToast($toast)
            .task {
                if let userId = authViewModel.currentUser?.id {
                    dismissedSharePrompts = SharePrompt.dismissed(for: userId)
                }
                await viewModel.fetchTrips()
                withAnimation(OuestTheme.Anim.smooth) {
                    cardsAppeared = true
                }
            }
            .sheet(isPresented: $showCreateTrip) {
                CreateTripView()
                    .environment(authViewModel)
                    .onDisappear {
                        Task { await viewModel.fetchTrips() }
                    }
            }
            .sheet(isPresented: $showJoinWithCode) {
                JoinWithCodeSheet { openedTripId = $0 }
                    .environment(authViewModel)
                    .onDisappear {
                        // Refresh trips in case user joined a new one
                        Task { await viewModel.fetchTrips() }
                    }
            }
            .sheet(item: $tripToEdit) { trip in
                editTripSheet(for: trip)
            }
            .sheet(item: $tripToShare) { trip in
                ShareTripSheet(trip: trip)
            }
            .sheet(isPresented: $showEditProfile) {
                EditProfileView()
                    .environment(authViewModel)
            }
            .alert("Delete Trip", isPresented: deleteAlertBinding) {
                Button("Cancel", role: .cancel) {
                    tripToDelete = nil
                }
                Button("Delete", role: .destructive) {
                    if let trip = tripToDelete {
                        Task {
                            if await viewModel.deleteTrip(trip) {
                                HapticFeedback.success()
                            } else {
                                HapticFeedback.error()
                                toast = .failure(
                                    viewModel.failure == .noPermission
                                        ? "Only the trip's owner can delete it."
                                        : "Couldn't delete this trip. Try again in a moment."
                                )
                            }
                        }
                    }
                    tripToDelete = nil
                }
            } message: {
                if let trip = tripToDelete {
                    Text("Are you sure you want to delete \"\(trip.title)\"? This cannot be undone.")
                }
            }
            .alert("Leave Trip", isPresented: leaveAlertBinding, presenting: tripToLeave) { trip in
                Button("Cancel", role: .cancel) {}
                Button("Leave", role: .destructive) { leave(trip) }
            } message: { trip in
                Text("\"\(trip.title)\" will be removed from your trips. Anything you added stays with the group, and you'll need an invite to come back.")
            }
        }
    }

    // MARK: - Getting Started

    /// A trip's polls or packing list, opened straight from the first-trip steps.
    private struct OpenedStep: Hashable {
        let tripId: UUID
        let isPolls: Bool
    }

    @ViewBuilder
    private var gettingStartedCard: some View {
        if !hideGettingStarted, let progress = gettingStarted, !progress.isComplete {
            GettingStartedCard(progress: progress) { step in
                let trip = viewModel.trips.first { $0.id == progress.tripId }
                switch step {
                case .trip: showCreateTrip = true
                case .plan, .cost, .join: openedTripId = trip?.id
                case .invite: tripToShare = trip
                case .vote: openedStep = trip.map { OpenedStep(tripId: $0.id, isPolls: true) }
                case .pack: openedStep = trip.map { OpenedStep(tripId: $0.id, isPolls: false) }
                case .passport: showEditProfile = true
                }
            } onDismiss: {
                hideGettingStarted = true
            }
            .padding(.horizontal, OuestTheme.Spacing.lg)
        }
    }

    private var hasPassport: Bool {
        authViewModel.currentUser?.nationality?.isEmpty == false
    }

    /// Changes once the first fetch lands, and whenever trips, crews or the passport do.
    private var gettingStartedKey: String {
        let trips = viewModel.trips.map(\.id.uuidString).joined()
        let crew = viewModel.tripMembers.values.map(\.count).reduce(0, +)
        return "\(cardsAppeared)\(trips)\(crew)\(hasPassport)"
    }

    private func loadGettingStarted() async {
        // Before the first fetch an empty list would read as "no trips yet".
        guard !hideGettingStarted, cardsAppeared else { return }
        let progress = try? await GettingStarted.load(
            trips: viewModel.activeTrips + viewModel.planningTrips + viewModel.completedTrips,
            members: viewModel.tripMembers,
            hasPassport: hasPassport
        )
        if !Task.isCancelled, let progress { gettingStarted = progress }
    }

    // MARK: - Delete Alert Binding

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { tripToDelete != nil },
            set: { if !$0 { tripToDelete = nil } }
        )
    }

    private var leaveAlertBinding: Binding<Bool> {
        Binding(
            get: { tripToLeave != nil },
            set: { if !$0 { tripToLeave = nil } }
        )
    }

    private func leave(_ trip: Trip) {
        Task {
            if await viewModel.leaveTrip(trip) {
                HapticFeedback.success()
                toast = .success("You left \(trip.title)")
            } else {
                HapticFeedback.error()
                toast = .failure("Couldn't leave the trip. Try again.")
            }
        }
    }

    // MARK: - Share Prompt

    /// The finished trip to offer for Explore, if there is one to ask about.
    private var sharePromptTrip: Trip? {
        guard let userId = authViewModel.currentUser?.id else { return nil }
        return SharePrompt.candidate(in: viewModel.trips, userId: userId, dismissed: dismissedSharePrompts)
    }

    private func share(_ trip: Trip, includeExpenses: Bool) {
        isSharingTrip = true
        Task {
            let shared = await viewModel.shareWithCommunity(trip, includeExpenses: includeExpenses)
            isSharingTrip = false
            if shared {
                UsageService.track(.sharePromptAccepted, tripId: trip.id)
                HapticFeedback.success()
                toast = .success("Shared on Explore")
            } else {
                // The card stays where it is, so the button is the retry.
                HapticFeedback.error()
                toast = .failure("Couldn't share the trip. Try again.")
            }
        }
    }

    private func dismissSharePrompt(for trip: Trip) {
        guard let userId = authViewModel.currentUser?.id else { return }
        SharePrompt.dismiss(trip.id, for: userId)
        dismissedSharePrompts.insert(trip.id)
    }

    // MARK: - Edit Sheet

    private func editTripSheet(for trip: Trip) -> some View {
        let vm = TripDetailViewModel()
        vm.populateFromTrip(trip)
        return EditTripView(viewModel: vm)
            .environment(authViewModel)
            .onDisappear {
                Task { await viewModel.fetchTrips() }
            }
    }

    // MARK: - Greeting Header

    private var greetingHeader: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.xs) {
            // Functional label
            Text("My Trips")
                .font(.subheadline)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
                .warmReveal(isVisible: cardsAppeared, delay: 0)

            // Hero greeting
            Text(personalGreeting)
                .font(OuestTheme.Typography.heroTitle)
                .foregroundStyle(OuestTheme.Colors.textPrimary)
                .warmReveal(isVisible: cardsAppeared, delay: 0.12)

            // Name + time-of-day icon
            if let firstName {
                HStack(spacing: OuestTheme.Spacing.sm) {
                    Text(firstName)
                        .font(OuestTheme.Typography.screenTitle)
                        .foregroundStyle(OuestTheme.Colors.inkGradient)

                    Image(systemName: greetingIcon)
                        .font(.system(size: 20))
                        .foregroundStyle(greetingIconGradient)
                        .bouncyAppear(isVisible: cardsAppeared, delay: 0.35)
                }
                .warmReveal(isVisible: cardsAppeared, delay: 0.22)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Greeting Helpers

    private var firstName: String? {
        authViewModel.currentUser?.fullName?.components(separatedBy: " ").first
    }

    private var personalGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let base: String
        switch hour {
        case 5..<12:  base = "Good morning"
        case 12..<17: base = "Good afternoon"
        default:      base = "Good evening"
        }
        return firstName != nil ? "\(base)," : base
    }

    private var greetingIcon: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12:  return "sun.max.fill"
        case 12..<17: return "sun.horizon.fill"
        default:      return "moon.stars.fill"
        }
    }

    private var greetingIconGradient: LinearGradient {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12:
            return LinearGradient(colors: [.orange, .yellow], startPoint: .top, endPoint: .bottom)
        case 12..<17:
            return LinearGradient(colors: [.orange, .pink], startPoint: .top, endPoint: .bottom)
        default:
            return LinearGradient(colors: [.indigo, .purple], startPoint: .top, endPoint: .bottom)
        }
    }

    // MARK: - Trip List

    private var tripListView: some View {
        ScrollView {
            LazyVStack(spacing: OuestTheme.Spacing.lg) {
                // Greeting + title header
                greetingHeader

                gettingStartedCard
                    .padding(.horizontal, -OuestTheme.Spacing.lg)

                // Offer to share a trip that has just ended
                if let trip = sharePromptTrip {
                    SharePromptCard(
                        trip: trip,
                        isSharing: isSharingTrip,
                        onShare: { includeExpenses in share(trip, includeExpenses: includeExpenses) },
                        onDismiss: { dismissSharePrompt(for: trip) }
                    )
                    .id(trip.id)
                    .transition(.opacity)
                    .onAppear { SharePrompt.trackShown(trip) }
                }

                // Featured upcoming trip
                if let upcoming = viewModel.upcomingTrip {
                    Section {
                        NavigationLink(value: upcoming.id) {
                            TripCardView(
                                trip: upcoming,
                                style: .featured,
                                members: viewModel.membersForTrip(upcoming),
                                namespace: tripCovers
                            )
                        }
                        .buttonStyle(ScaledButtonStyle(scale: 0.98))
                        .contextMenu { tripContextMenu(for: upcoming) }
                        .fadeSlideIn(isVisible: cardsAppeared, delay: 0)
                    } header: {
                        sectionHeader("Up Next", icon: "sparkles")
                    }
                }

                // Active trips
                if !viewModel.activeTrips.isEmpty {
                    tripSection("Active", icon: "airplane.departure", trips: viewModel.activeTrips, startIndex: 1)
                }

                // Planning trips
                if !viewModel.planningTrips.isEmpty {
                    tripSection("Planning", icon: "pencil.and.list.clipboard", trips: viewModel.planningTrips, startIndex: viewModel.activeTrips.count + 1)
                }

                // Past trips (collapsible)
                if !viewModel.completedTrips.isEmpty {
                    pastTripsSection
                }
            }
            .padding(.horizontal, OuestTheme.Spacing.lg)
            .padding(.top, OuestTheme.Spacing.sm)
            .padding(.bottom, OuestTheme.Layout.tabBarInset)
            .animation(OuestTheme.Anim.smooth, value: sharePromptTrip?.id)
        }
        .background(
            LinearGradient(
                colors: [OuestTheme.Colors.surface, OuestTheme.Colors.surfaceSecondary],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationDestination(for: UUID.self) { tripId in
            TripDetailView(tripId: tripId, zoomSourceId: tripId, zoomNamespace: tripCovers)
                .environment(authViewModel)
        }
    }

    private func tripSection(_ title: String, icon: String, trips: [Trip], startIndex: Int) -> some View {
        Section {
            ForEach(Array(trips.enumerated()), id: \.element.id) { index, trip in
                NavigationLink(value: trip.id) {
                    TripCardView(
                        trip: trip,
                        style: .standard,
                        members: viewModel.membersForTrip(trip),
                        namespace: tripCovers
                    )
                }
                .buttonStyle(ScaledButtonStyle(scale: 0.98))
                .contextMenu { tripContextMenu(for: trip) }
                .fadeSlideIn(isVisible: cardsAppeared, delay: Double(startIndex + index) * 0.06)
            }
        } header: {
            sectionHeader(title, icon: icon)
        }
    }

    // MARK: - Past Trips (Collapsible)

    private var pastTripsSection: some View {
        Section {
            if showPastTrips {
                ForEach(Array(viewModel.completedTrips.enumerated()), id: \.element.id) { index, trip in
                    NavigationLink(value: trip.id) {
                        TripCardView(
                            trip: trip,
                            style: .standard,
                            members: viewModel.membersForTrip(trip)
                        )
                    }
                    .buttonStyle(ScaledButtonStyle(scale: 0.98))
                    .contextMenu { tripContextMenu(for: trip) }
                    .fadeSlideIn(isVisible: showPastTrips, delay: Double(index) * 0.06)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        } header: {
            pastTripsHeader
        }
    }

    private var pastTripsHeader: some View {
        Button {
            HapticFeedback.light()
            withAnimation(OuestTheme.Anim.smooth) {
                showPastTrips.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle")
                    .font(.subheadline)
                Text("Past Trips")
                    .font(OuestTheme.Typography.sectionTitle)
                Text("(\(viewModel.completedTrips.count))")
                    .font(OuestTheme.Typography.caption)
                    .foregroundStyle(OuestTheme.Colors.textSecondary.opacity(0.7))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .rotationEffect(.degrees(showPastTrips ? 90 : 0))
                    .animation(OuestTheme.Anim.smooth, value: showPastTrips)
            }
            .foregroundStyle(OuestTheme.Colors.textSecondary)
            .padding(.top, OuestTheme.Spacing.sm)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Context Menu

    @ViewBuilder
    private func tripContextMenu(for trip: Trip) -> some View {
        let role = viewModel.role(of: authViewModel.currentUser?.id, in: trip)

        // Share — opens full share sheet with invite link + QR code
        Button {
            tripToShare = trip
        } label: {
            Label("Share Trip", systemImage: "square.and.arrow.up")
        }

        if role?.canEdit == true {
            // Edit
            Button {
                tripToEdit = trip
            } label: {
                Label("Edit Trip", systemImage: "pencil")
            }

            // Status submenu
            Menu {
                ForEach(TripStatus.allCases, id: \.self) { status in
                    if status != trip.status {
                        Button {
                            HapticFeedback.medium()
                            Task {
                                withAnimation(OuestTheme.Anim.smooth) {
                                    // Optimistic local update for snappy feel
                                }
                                await viewModel.updateTripStatus(trip, to: status)
                            }
                        } label: {
                            Label("Mark as \(status.label)", systemImage: status.icon)
                        }
                    }
                }
            } label: {
                Label("Change Status", systemImage: "arrow.triangle.2.circlepath")
            }
        }

        // Only the owner can delete a trip; everyone else can leave it.
        if let role {
            Divider()

            if role.canLeave {
                Button(role: .destructive) {
                    tripToLeave = trip
                } label: {
                    Label("Leave Trip", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } else {
                Button(role: .destructive) {
                    tripToDelete = trip
                } label: {
                    Label("Delete Trip", systemImage: "trash")
                }
            }
        }
    }


    private func sectionHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.subheadline)
            Text(title)
                .font(OuestTheme.Typography.sectionTitle)
            Spacer()
        }
        .foregroundStyle(OuestTheme.Colors.textSecondary)
        .padding(.top, OuestTheme.Spacing.sm)
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        // No first-trip checklist here: this already asks for the first trip,
        // and the card would push the invite-code button off screen.
        ScrollView {
        VStack(spacing: OuestTheme.Spacing.xxl) {
            greetingHeader
                .padding(.horizontal, OuestTheme.Spacing.lg)
                .padding(.top, OuestTheme.Spacing.sm)

            OuestEmptyState(
                symbol: "globe.americas.fill",
                title: "Where to next?",
                message: "Your trips land here once you plan one — or join a friend's with a code.",
                primary: .init("Plan a trip") {
                    showCreateTrip = true
                },
                secondary: .init("Got an invite code?") {
                    HapticFeedback.light()
                    showJoinWithCode = true
                }
            )
        }
        .padding(.bottom, OuestTheme.Layout.tabBarInset)
        }
    }

    // MARK: - Skeleton Loading

    private var skeletonLoadingView: some View {
        ScrollView {
            VStack(spacing: OuestTheme.Spacing.lg) {
                // Greeting skeleton
                VStack(alignment: .leading, spacing: OuestTheme.Spacing.xs) {
                    SkeletonView(width: 70, height: 14)
                    SkeletonView(width: 200, height: 30)
                    SkeletonView(width: 90, height: 24)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Skeleton featured card
                SkeletonView(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.xl))

                // Skeleton standard cards
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonTripCard()
                }
            }
            .padding(.horizontal, OuestTheme.Spacing.lg)
            .padding(.top, OuestTheme.Spacing.sm)
        }
    }
}

#Preview {
    HomeView()
        .environment(AuthViewModel())
}
