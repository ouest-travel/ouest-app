import Foundation
import Testing
@testable import Ouest

@Suite("AuthViewModel")
struct AuthViewModelTests {

    @Test("Initial state is loading and not authenticated")
    @MainActor
    func initialState() {
        let vm = AuthViewModel()
        #expect(vm.isLoading == true)
        #expect(vm.isAuthenticated == false)
        #expect(vm.currentUser == nil)
        #expect(vm.errorMessage == nil)
        #expect(vm.needsEmailConfirmation == false)
    }

    @Test("restoreSession sets isLoading to false when no session")
    @MainActor
    func restoreSessionNoSession() async throws {
        try #require(Secrets.isConfigured, "Supabase not configured — skipping network test")
        let vm = AuthViewModel()
        await vm.restoreSession()
        #expect(vm.isLoading == false)
    }

    @Test("signIn with empty credentials produces error")
    @MainActor
    func signInEmptyCredentials() async throws {
        try #require(Secrets.isConfigured, "Supabase not configured — skipping network test")
        let vm = AuthViewModel()
        await vm.signIn(email: "", password: "")
        #expect(vm.isLoading == false)
        #expect(vm.isAuthenticated == false)
        #expect(vm.errorMessage != nil)
    }

    @Test("signIn with invalid credentials produces error")
    @MainActor
    func signInInvalidCredentials() async throws {
        try #require(Secrets.isConfigured, "Supabase not configured — skipping network test")
        let vm = AuthViewModel()
        await vm.signIn(email: "notreal@fake.com", password: "wrongpassword123")
        #expect(vm.isLoading == false)
        #expect(vm.isAuthenticated == false)
        #expect(vm.errorMessage != nil)
    }

    @Test("signOut resets state")
    @MainActor
    func signOutResetsState() async throws {
        try #require(Secrets.isConfigured, "Supabase not configured — skipping network test")
        let vm = AuthViewModel()
        // Simulate some state
        vm.isAuthenticated = true
        vm.needsEmailConfirmation = true
        // Signing out halfway through onboarding must not carry it over to
        // the next account that signs in.
        vm.needsOnboarding = true

        await vm.signOut()
        #expect(vm.isAuthenticated == false)
        #expect(vm.currentUser == nil)
        #expect(vm.needsEmailConfirmation == false)
        #expect(vm.needsOnboarding == false)
    }

    @Test("An invite waits until the person has signed in and has a username")
    @MainActor
    func linksWaitForSetup() {
        let vm = AuthViewModel()
        #expect(!vm.isReadyForLinks)

        vm.isLoading = false
        #expect(!vm.isReadyForLinks)

        // Signed in, still in setup: joining now would put someone with no
        // name in front of the group.
        vm.isAuthenticated = true
        vm.needsOnboarding = true
        #expect(!vm.isReadyForLinks)

        vm.needsOnboarding = false
        #expect(vm.isReadyForLinks)

        vm.isPasswordRecovery = true
        #expect(!vm.isReadyForLinks)
    }

    @Test("Finishing setup starts the tour, unless an invite is waiting")
    @MainActor
    func tourGivesWayToInvite() throws {
        let defaults = UserDefaults.standard
        defer {
            defaults.removeObject(forKey: JoinTripView.pendingKey)
            defaults.removeObject(forKey: AppTourView.pendingKey)
        }
        let vm = AuthViewModel()
        vm.currentUser = try JSONDecoder().decode(
            Profile.self,
            from: Data(#"{"id":"11111111-1111-1111-1111-111111111111","email":"a@b.c","handle":"sam"}"#.utf8)
        )

        // The tour is a full-screen cover, so it would hide the invite.
        defaults.set("GsBuCmQh", forKey: JoinTripView.pendingKey)
        defaults.removeObject(forKey: AppTourView.pendingKey)
        vm.completeOnboarding()
        #expect(!defaults.bool(forKey: AppTourView.pendingKey))

        // So would a trip or profile link opened before signing up.
        defaults.removeObject(forKey: JoinTripView.pendingKey)
        vm.hasLinkWaiting = true
        vm.completeOnboarding()
        #expect(!defaults.bool(forKey: AppTourView.pendingKey))

        vm.hasLinkWaiting = false
        vm.completeOnboarding()
        #expect(defaults.bool(forKey: AppTourView.pendingKey))
    }
}
