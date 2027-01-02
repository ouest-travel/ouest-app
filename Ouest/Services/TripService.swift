import Foundation
import Supabase

/// Handles all trip-related Supabase operations
enum TripService {

    // MARK: - Trip CRUD

    /// Fetch all trips the current user is a member of
    static func fetchMyTrips() async throws -> [Trip] {
        let userId = try await SupabaseManager.client.auth.session.user.id

        // Get trip IDs the user is a member of
        let memberRows: [TripMemberID] = try await SupabaseManager.client
            .from("trip_members")
            .select("trip_id")
            .eq("user_id", value: userId)
            .execute()
            .value

        guard !memberRows.isEmpty else { return [] }

        let tripIds = memberRows.map(\.tripId)

        let trips: [Trip] = try await SupabaseManager.client
            .from("trips")
            .select()
            .in("id", values: tripIds)
            .order("updated_at", ascending: false)
            .execute()
            .value

        return trips
    }

    /// Fetch a single trip by ID
    static func fetchTrip(id: UUID) async throws -> Trip {
        try await SupabaseManager.client
            .from("trips")
            .select()
            .eq("id", value: id)
            .single()
            .execute()
            .value
    }

    /// Create a new trip
    static func createTrip(_ payload: CreateTripPayload) async throws -> Trip {
        try await SupabaseManager.client
            .from("trips")
            .insert(payload)
            .select()
            .single()
            .execute()
            .value
    }

    /// Update an existing trip
    static func updateTrip(id: UUID, _ payload: UpdateTripPayload) async throws -> Trip {
        try await SupabaseManager.client
            .from("trips")
            .update(payload)
            .eq("id", value: id)
            .select()
            .single()
            .execute()
            .value
    }

    /// Ask the `destination-image` Edge Function to give the trip a stock
    /// Unsplash cover of its destination. The function writes the cover and
    /// attribution onto the trip itself (RLS-checked) and returns what it
    /// applied — `nil` when it left the trip alone (user-uploaded cover,
    /// or no photo found for that destination).
    static func applyDestinationCover(tripId: UUID) async throws -> DestinationCover? {
        let response: DestinationCoverResponse = try await SupabaseManager.client.functions.invoke(
            "destination-image",
            options: .init(body: ["tripId": tripId.uuidString])
        )
        guard response.success else {
            throw TripServiceError.destinationCoverFailed(response.error ?? "Unknown error")
        }
        return response.applied == true ? response.image : nil
    }

    /// Delete a trip (owner only)
    static func deleteTrip(id: UUID) async throws {
        struct DeletedRow: Decodable { let id: UUID }

        // Row-level security skips a trip you don't own instead of raising an
        // error, so ask for the deleted row to know it really went.
        let deleted: [DeletedRow] = try await SupabaseManager.client
            .from("trips")
            .delete()
            .eq("id", value: id)
            .select("id")
            .execute()
            .value
        guard !deleted.isEmpty else { throw TripServiceError.notDeleted }
    }

    // MARK: - Trip Members

    /// Fetch members of a trip, with their profile data
    static func fetchMembers(tripId: UUID) async throws -> [TripMember] {
        try await SupabaseManager.client
            .from("trip_members")
            .select("*, profile:profiles!trip_members_user_id_fkey(*)")
            .eq("trip_id", value: tripId)
            .order("joined_at")
            .execute()
            .value
    }

    /// Add a member to a trip
    static func addMember(_ payload: AddMemberPayload) async throws -> TripMember {
        try await SupabaseManager.client
            .from("trip_members")
            .insert(payload)
            .select("*, profile:profiles!trip_members_user_id_fkey(*)")
            .single()
            .execute()
            .value
    }

    /// Update a member's role
    static func updateMemberRole(memberId: UUID, role: MemberRole) async throws {
        try await SupabaseManager.client
            .from("trip_members")
            .update(["role": role.rawValue])
            .eq("id", value: memberId)
            .execute()
    }

    /// Remove a member from a trip
    static func removeMember(memberId: UUID) async throws {
        try await SupabaseManager.client
            .from("trip_members")
            .delete()
            .eq("id", value: memberId)
            .execute()
    }

    /// Take the current user off a trip. Already being off it counts as done.
    static func leaveTrip(id: UUID) async throws {
        let userId = try await SupabaseManager.client.auth.session.user.id
        try await SupabaseManager.client
            .from("trip_members")
            .delete()
            .eq("trip_id", value: id)
            .eq("user_id", value: userId)
            .execute()
    }

    /// Fetch lightweight member previews for multiple trips in one query (home screen)
    static func fetchMemberPreviews(tripIds: [UUID]) async throws -> [TripMemberPreview] {
        try await SupabaseManager.client
            .from("trip_members")
            .select("id, trip_id, user_id, role, profile:profiles!trip_members_user_id_fkey(avatar_url, full_name)")
            .in("trip_id", values: tripIds)
            .execute()
            .value
    }

    /// Search profiles by handle for inviting to a trip
    static func searchProfiles(query: String) async throws -> [Profile] {
        guard let filter = profileSearchFilter(query) else { return [] }
        return try await SupabaseManager.client
            .from("profiles")
            .select()
            .or(filter)
            .limit(10)
            .execute()
            .value
    }

    /// Fetch public/discover trips for the Explore feed (only completed trips)
    static func fetchPublicTrips(matching search: String? = nil, limit: Int = 20, offset: Int = 0) async throws -> [Trip] {
        let now = ISO8601DateFormatter().string(from: Date())
        var request = SupabaseManager.client
            .from("trips")
            .select()
            .eq("is_public", value: true)
            .lte("end_date", value: now)
        if let search {
            guard let filter = publicTripSearchFilter(search) else { return [] }
            request = request.or(filter)
        }
        return try await request
            .order("created_at", ascending: false)
            .range(from: offset, to: offset + limit - 1)
            .execute()
            .value
    }

    /// What a search is compared against, shared by the server query and
    /// the on-screen filter so the two agree. Lowercased, single-spaced,
    /// and without the characters that would act as wildcards or end the
    /// quoted value in a PostgREST filter. `_` stays: handles use it, and
    /// as a LIKE wildcard it can only match a little too much.
    static func searchTerms(_ raw: String) -> String {
        let cleaned = raw.lowercased().map { "%*\\\"".contains($0) ? " " : $0 }
        return String(cleaned).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// PostgREST `or` filter for people by handle, name or email. Quoted
    /// for the same reason as trips: unquoted, "Lisbon, Portugal" typed
    /// into Explore's search made this request fail.
    static func profileSearchFilter(_ raw: String) -> String? {
        let terms = searchTerms(raw)
        guard !terms.isEmpty else { return nil }
        let pattern = "\"%\(terms)%\""
        return "handle.ilike.\(pattern),full_name.ilike.\(pattern),email.ilike.\(pattern)"
    }

    /// PostgREST `or` filter for trips whose title or destination contains
    /// the search, or nil when there is too little to search for. The value
    /// is quoted because PostgREST splits `or` conditions on commas, and
    /// most destinations are written "City, Country".
    static func publicTripSearchFilter(_ raw: String) -> String? {
        let terms = searchTerms(raw)
        guard terms.count >= 2 else { return nil }
        let pattern = "\"%\(terms)%\""
        return "title.ilike.\(pattern),destination.ilike.\(pattern)"
    }

    /// Fetch a single profile by handle (case-insensitive). Used for
    /// /u/:handle deep links. Returns nil if no such handle exists.
    static func fetchProfile(byHandle handle: String) async throws -> Profile? {
        let trimmed = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        guard !trimmed.isEmpty else { return nil }
        let results: [Profile] = try await SupabaseManager.client
            .from("profiles")
            .select()
            .ilike("handle", pattern: trimmed)
            .limit(1)
            .execute()
            .value
        return results.first
    }

    /// Whether nobody else has this handle. An exact match, because the `_`
    /// allowed in handles is a wildcard to `ilike`.
    static func isHandleAvailable(_ handle: String) async throws -> Bool {
        struct Row: Decodable { let id: UUID }
        let userId = try await SupabaseManager.client.auth.session.user.id
        let taken: [Row] = try await SupabaseManager.client
            .from("profiles")
            .select("id")
            .eq("handle", value: handle)
            .neq("id", value: userId)
            .limit(1)
            .execute()
            .value
        return taken.isEmpty
    }

    /// Fetch a single profile by user ID
    static func fetchProfile(userId: UUID) async throws -> Profile {
        try await SupabaseManager.client
            .from("profiles")
            .select()
            .eq("id", value: userId)
            .single()
            .execute()
            .value
    }

    /// Fetch public trips by a specific user
    static func fetchUserPublicTrips(userId: UUID) async throws -> [Trip] {
        try await SupabaseManager.client
            .from("trips")
            .select()
            .eq("created_by", value: userId)
            .eq("is_public", value: true)
            .order("created_at", ascending: false)
            .execute()
            .value
    }
    // MARK: - Invite Links

    /// Generate a random 8-character invite code (base62, excludes confusable chars)
    static func generateInviteCode() -> String {
        let chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789"
        return String((0..<8).map { _ in chars.randomElement()! })
    }

    /// Create a new invite code for a trip
    static func createInvite(_ payload: CreateInvitePayload) async throws -> TripInvite {
        try await SupabaseManager.client
            .from("trip_invites")
            .insert(payload)
            .select()
            .single()
            .execute()
            .value
    }

    /// Fetch all invites for a trip
    static func fetchInvites(tripId: UUID) async throws -> [TripInvite] {
        try await SupabaseManager.client
            .from("trip_invites")
            .select()
            .eq("trip_id", value: tripId)
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// Revoke an invite (set is_active = false)
    static func revokeInvite(id: UUID) async throws {
        try await SupabaseManager.client
            .from("trip_invites")
            .update(["is_active": false])
            .eq("id", value: id)
            .execute()
    }

    /// Join a trip via invite code (atomic RPC). Returns the trip_id.
    static func joinViaInvite(code: String) async throws -> UUID {
        try await SupabaseManager.client
            .rpc("join_trip_via_invite", params: ["_code": code])
            .execute()
            .value
    }

    /// Validate/preview an invite code without joining.
    static func validateInvite(code: String) async throws -> InvitePreview {
        let results: [InvitePreview] = try await SupabaseManager.client
            .rpc("validate_invite", params: ["_code": code])
            .execute()
            .value
        guard let preview = results.first else {
            throw NSError(
                domain: "TripService", code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Invalid invite code"]
            )
        }
        return preview
    }
}

// MARK: - Helper types for partial selects

private struct TripMemberID: Codable {
    let tripId: UUID
    enum CodingKeys: String, CodingKey {
        case tripId = "trip_id"
    }
}

// MARK: - Errors

enum TripServiceError: LocalizedError {
    case destinationCoverFailed(String)
    /// Nothing was deleted: the person isn't the trip's owner.
    case notDeleted

    var errorDescription: String? {
        switch self {
        case .destinationCoverFailed(let message): return message
        case .notDeleted: return "You don't have permission to delete this trip."
        }
    }
}
