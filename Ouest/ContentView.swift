import SwiftUI

struct ContentView: View {
    @Environment(AuthViewModel.self) private var authViewModel
    @Environment(\.pendingDeepLink) private var pendingDeepLink
    // Each sheet opens from its own value. A separate "is showing" flag could
    // present the sheet before the value was in place, leaving it blank.
    @State private var invite: Linked<String>?
    /// Kept on disk, because an email sign-up can leave the app, or restart
    /// it, between opening the invite and being able to use it.
    @AppStorage(JoinTripView.pendingKey) private var savedInvite: String?
    @State private var joinedTripId: UUID?
    @State private var linkedTrip: Linked<UUID>?
    @State private var linkedRequirements: Linked<UUID>?
    @State private var linkedUser: Linked<UUID>?

    var body: some View {
        Group {
            if authViewModel.isLoading {
                SplashView()
                    .transition(.opacity)
            } else if authViewModel.isAuthenticated {
                if authViewModel.isPasswordRecovery {
                    NewPasswordView()
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else if authViewModel.needsOnboarding {
                    OnboardingView()
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    MainTabView()
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            } else {
                LoginView()
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(OuestTheme.Anim.smooth, value: authViewModel.isLoading)
        .animation(OuestTheme.Anim.smooth, value: authViewModel.isAuthenticated)
        .animation(OuestTheme.Anim.smooth, value: authViewModel.needsOnboarding)
        .animation(OuestTheme.Anim.smooth, value: authViewModel.isPasswordRecovery)
        .task {
            await authViewModel.restoreSession()
        }
        .onChange(of: pendingDeepLink.wrappedValue) { _, destination in
            handleDeepLink(destination)
        }
        .onChange(of: authViewModel.isReadyForLinks) { _, isReady in
            if isReady {
                // Handle whatever was waiting for sign-in and setup
                openSavedInvite()
                handleDeepLink(pendingDeepLink.wrappedValue)
            }
        }
        .sheet(item: $invite, onDismiss: {
            savedInvite = nil
            // Only once the invite is gone: two sheets can't be up together.
            if let tripId = joinedTripId {
                joinedTripId = nil
                linkedTrip = Linked(id: tripId)
            }
        }) { invite in
            JoinTripView(inviteCode: invite.id) { joinedTripId = $0 }
        }
        .sheet(item: $linkedTrip) { trip in
            NavigationStack {
                TripDetailView(tripId: trip.id)
                    .environment(authViewModel)
            }
        }
        .sheet(item: $linkedRequirements) { trip in
            NavigationStack {
                TripDetailView(tripId: trip.id, opensEntryRequirements: true)
                    .environment(authViewModel)
            }
        }
        .sheet(item: $linkedUser) { user in
            NavigationStack {
                UserProfileView(userId: user.id)
                    .environment(authViewModel)
            }
        }
    }

    private func handleDeepLink(_ destination: DeepLinkRouter.Destination?) {
        guard let destination else { return }

        // Auth callbacks land BEFORE the user is authenticated — that's their
        // whole job — so handle them first, outside the `isAuthenticated`
        // guard. The Supabase client parses tokens off the URL, persists the
        // session, and flips AuthViewModel state to trigger the LoginView →
        // MainTabView transition.
        if case .authCallback(let url) = destination {
            Task { await authViewModel.handleAuthCallback(url: url) }
            pendingDeepLink.wrappedValue = nil
            return
        }

        // Saved rather than left pending, where the email-confirmation link
        // would replace it.
        if case .joinTrip(let code) = destination {
            savedInvite = code
            pendingDeepLink.wrappedValue = nil
            openSavedInvite()
            return
        }

        guard authViewModel.isReadyForLinks else {
            authViewModel.hasLinkWaiting = true
            return
        }
        authViewModel.hasLinkWaiting = false

        switch destination {
        case .tripDetail(let id):
            linkedTrip = Linked(id: id)
        case .tripEntryRequirements(let id):
            linkedRequirements = Linked(id: id)
        case .userProfile(let id):
            linkedUser = Linked(id: id)
        case .userProfileByHandle(let handle):
            // Resolve handle → user ID before opening the profile sheet.
            // If lookup fails (404 / unknown handle), silently drop the link
            // rather than showing an empty sheet.
            Task {
                if let profile = try? await TripService.fetchProfile(byHandle: handle) {
                    await MainActor.run {
                        linkedUser = Linked(id: profile.id)
                    }
                }
            }
        case .authCallback, .joinTrip:
            // Already handled above; unreachable, but the switch must be
            // exhaustive.
            break
        }

        pendingDeepLink.wrappedValue = nil
    }

    private func openSavedInvite() {
        guard authViewModel.isReadyForLinks, let savedInvite else { return }
        UsageService.track(.shareLinkOpened)
        invite = Linked(id: savedInvite)
    }
}

/// What a link points at, in the form a sheet needs.
private struct Linked<ID: Hashable>: Identifiable {
    let id: ID
}

#Preview {
    ContentView()
        .environment(AuthViewModel())
}
