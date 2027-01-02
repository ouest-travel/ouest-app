import Foundation
import Observation

/// Manages the list of user's trips (Home screen)
@MainActor @Observable
final class TripsViewModel {
    var trips: [Trip] = []
    var tripMembers: [UUID: [TripMemberPreview]] = [:]
    var isLoading = false

    var failure: OuestError?

    var failureDetail: String?

    /// Filtered trips by status
    var planningTrips: [Trip] { trips.filter { $0.status == .planning } }
    var activeTrips: [Trip] { trips.filter { $0.status == .active } }
    var completedTrips: [Trip] { trips.filter { $0.status == .completed } }

    /// The next upcoming trip (soonest start date in the future)
    var upcomingTrip: Trip? {
        trips
            .filter { $0.status != .completed && $0.startDate != nil && ($0.daysUntilStart ?? 0) >= 0 }
            .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
            .first
    }

    /// Get member previews for a specific trip
    func membersForTrip(_ trip: Trip) -> [TripMemberPreview] {
        tripMembers[trip.id] ?? []
    }

    /// The user's role in a trip, or nil until its members have loaded.
    func role(of userId: UUID?, in trip: Trip) -> MemberRole? {
        membersForTrip(trip).first { $0.userId == userId }?.role
    }

    func fetchTrips() async {
        isLoading = trips.isEmpty // Only show loading on first load

        failure = nil

        failureDetail = nil

        do {
            trips = try await TripService.fetchMyTrips()

            // Batch-fetch member previews for all trips
            if !trips.isEmpty {
                let allMembers = try await TripService.fetchMemberPreviews(
                    tripIds: trips.map(\.id)
                )
                tripMembers = Dictionary(grouping: allMembers, by: \.tripId)
            }
        } catch {

            failure = OuestError(error)

            failureDetail = error.localizedDescription
        }

        isLoading = false
    }

    func deleteTrip(_ trip: Trip) async -> Bool {
        do {
            try await TripService.deleteTrip(id: trip.id)
            trips.removeAll { $0.id == trip.id }
            tripMembers.removeValue(forKey: trip.id)
            return true
        } catch {

            failure = OuestError(error)

            failureDetail = error.localizedDescription
            return false
        }
    }

    /// Leave someone else's trip. Returns whether it worked, so the caller
    /// can confirm it or let the person try again.
    func leaveTrip(_ trip: Trip) async -> Bool {
        do {
            try await TripService.leaveTrip(id: trip.id)
            trips.removeAll { $0.id == trip.id }
            tripMembers.removeValue(forKey: trip.id)
            return true
        } catch {
            #if DEBUG
            print("[Trips] leaveTrip failed: \(error)")
            #endif
            return false
        }
    }

    /// Make a trip public so it shows in Explore, with or without its
    /// expenses. Returns whether it worked, so the caller can confirm it or
    /// let the person try again.
    func shareWithCommunity(_ trip: Trip, includeExpenses: Bool) async -> Bool {
        do {
            let updated = try await TripService.updateTrip(
                id: trip.id,
                UpdateTripPayload(
                    isPublic: true,
                    expensesPublic: trip.expensesPublicChange(to: includeExpenses)
                )
            )
            if let index = trips.firstIndex(where: { $0.id == trip.id }) {
                trips[index] = updated
            }
            return true
        } catch {
            #if DEBUG
            print("[Trips] shareWithCommunity failed: \(error)")
            #endif
            return false
        }
    }

    func updateTripStatus(_ trip: Trip, to status: TripStatus) async {
        do {
            let updated = try await TripService.updateTrip(
                id: trip.id,
                UpdateTripPayload(status: status)
            )
            if let index = trips.firstIndex(where: { $0.id == trip.id }) {
                trips[index] = updated
            }
        } catch {

            failure = OuestError(error)

            failureDetail = error.localizedDescription
        }
    }
}
