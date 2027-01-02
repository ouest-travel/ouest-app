import Foundation
import Observation

extension Notification.Name {
    /// Posted after joining a trip, so Home can list it.
    static let tripJoined = Notification.Name("OuestTripJoined")
    /// Posted after leaving a trip, so Home can drop it.
    static let tripLeft = Notification.Name("OuestTripLeft")
}

/// Manages state for the join-trip-via-invite flow.
@MainActor @Observable
final class JoinTripViewModel {
    var preview: InvitePreview?
    var isLoading = false
    var isJoining = false

    var failure: OuestError?

    var failureDetail: String?
    var joinedTripId: UUID?

    /// Load the invite preview (trip info) without joining.
    func loadPreview(code: String) async {
        isLoading = true

        failure = nil

        failureDetail = nil
        do {
            preview = try await TripService.validateInvite(code: code)
        } catch {

            failure = OuestError(error)

            failureDetail = error.localizedDescription
        }
        isLoading = false
    }

    /// Join the trip via invite code. On success, sets `joinedTripId`.
    func joinTrip(code: String) async {
        isJoining = true

        failure = nil

        failureDetail = nil
        do {
            joinedTripId = try await TripService.joinViaInvite(code: code)
            NotificationCenter.default.post(name: .tripJoined, object: nil)
        } catch {

            failure = OuestError(error)

            failureDetail = error.localizedDescription
        }
        isJoining = false
    }
}
