import Testing
import Foundation
@testable import Ouest

@Suite("TripsViewModel")
struct TripsViewModelTests {

    @Test("Initial state is empty and not loading")
    @MainActor
    func initialState() {
        let vm = TripsViewModel()
        #expect(vm.trips.isEmpty)
        #expect(vm.isLoading == false)
        #expect(vm.failure == nil)
        #expect(vm.failureDetail == nil)
    }

    /// Home picks its message from this: someone who isn't the owner should
    /// hear why the trip is still there, not "try again".
    @Test("A trip that wasn't deleted reads as a permission problem")
    func notDeletedIsNoPermission() {
        #expect(OuestError(TripServiceError.notDeleted) == .noPermission)
    }

    @Test("Filtered trip arrays work correctly")
    @MainActor
    func filteredTrips() {
        let vm = TripsViewModel()
        vm.trips = [
            makeTrip(status: .planning),
            makeTrip(status: .planning),
            makeTrip(status: .active),
            makeTrip(status: .completed),
        ]

        #expect(vm.planningTrips.count == 2)
        #expect(vm.activeTrips.count == 1)
        #expect(vm.completedTrips.count == 1)
    }

    @Test("upcomingTrip returns soonest future trip")
    @MainActor
    func upcomingTrip() {
        let vm = TripsViewModel()
        let soon = makeTrip(
            title: "Soon",
            status: .planning,
            start: Date().addingTimeInterval(5 * 86400)
        )
        let later = makeTrip(
            title: "Later",
            status: .planning,
            start: Date().addingTimeInterval(30 * 86400)
        )
        let past = makeTrip(
            title: "Past",
            status: .completed,
            start: Date().addingTimeInterval(-10 * 86400)
        )

        vm.trips = [later, past, soon]
        #expect(vm.upcomingTrip?.title == "Soon")
    }

    @Test("Only the owner is kept from leaving, so a trip is never left unmanaged")
    @MainActor
    func whoCanLeave() {
        let vm = TripsViewModel()
        let trip = makeTrip(status: .planning)
        let owner = UUID(), editor = UUID(), viewer = UUID()
        vm.trips = [trip]
        vm.tripMembers[trip.id] = [(owner, MemberRole.owner), (editor, .editor), (viewer, .viewer)].map {
            TripMemberPreview(id: UUID(), tripId: trip.id, userId: $0.0, role: $0.1, profile: nil)
        }

        #expect(vm.role(of: owner, in: trip)?.canLeave == false)
        #expect(vm.role(of: editor, in: trip)?.canLeave == true)
        #expect(vm.role(of: viewer, in: trip)?.canLeave == true)
        // Unknown until members load: neither Leave nor Delete is offered.
        #expect(vm.role(of: UUID(), in: trip) == nil)
    }

    @Test("upcomingTrip is nil when no trips")
    @MainActor
    func noUpcomingTrip() {
        let vm = TripsViewModel()
        #expect(vm.upcomingTrip == nil)
    }

    @Test("fetchTrips with Supabase configured")
    @MainActor
    func fetchTrips() async throws {
        try #require(Secrets.isConfigured, "Supabase not configured — skipping network test")
        let vm = TripsViewModel()
        await vm.fetchTrips()
        // Should complete without crashing, may return empty array for fresh account
        #expect(vm.isLoading == false)
    }

    // MARK: - Helper

    private func makeTrip(
        title: String = "Test",
        status: TripStatus = .planning,
        start: Date? = nil
    ) -> Trip {
        Trip(
            id: UUID(),
            createdBy: UUID(),
            title: title,
            destination: "Somewhere",
            description: nil,
            coverImageUrl: nil,
            startDate: start,
            endDate: start.map { $0.addingTimeInterval(7 * 86400) },
            status: status,
            isPublic: false,
            createdAt: Date(),
            updatedAt: Date()
        )
    }
}
