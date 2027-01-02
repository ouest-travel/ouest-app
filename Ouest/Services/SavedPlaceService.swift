import CoreLocation
import Foundation
import Supabase

/// My Pins. Row-level security limits every call to the signed-in user's pins.
enum SavedPlaceService {

    static func fetch() async throws -> [SavedPlace] {
        try await SupabaseManager.client
            .from("saved_places")
            .select()
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// Saves a pin. A place that is already pinned stays one pin, and gains
    /// the new note.
    static func save(_ draft: SavedPlaceDraft) async throws {
        var draft = draft
        // The city the place is really in beats the trip's destination text.
        if let latitude = draft.latitude, let longitude = draft.longitude,
           let placemark = try? await CLGeocoder().reverseGeocodeLocation(
               CLLocation(latitude: latitude, longitude: longitude)).first,
           let locality = placemark.locality {
            draft.city = locality
        }

        struct Row: Encodable {
            let userId: UUID
            let draft: SavedPlaceDraft
            enum CodingKeys: String, CodingKey { case userId = "user_id" }
            func encode(to encoder: Encoder) throws {
                try draft.encode(to: encoder)
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(userId, forKey: .userId)
            }
        }
        let userId = try await SupabaseManager.client.auth.session.user.id
        do {
            try await SupabaseManager.client
                .from("saved_places")
                .insert(Row(userId: userId, draft: draft))
                .execute()
        } catch let error as PostgrestError where error.code == "23505" {
            guard let pinned = try await fetch().first(where: draft.isSamePlace),
                  let note = draft.note(addedTo: pinned.note) else { return }
            try await SupabaseManager.client
                .from("saved_places")
                .update(["note": note])
                .eq("id", value: pinned.id)
                .execute()
        }
    }

    static func delete(id: UUID) async throws {
        try await SupabaseManager.client
            .from("saved_places")
            .delete()
            .eq("id", value: id)
            .execute()
    }

    /// Appends the pinned place to a trip day.
    static func add(_ place: SavedPlace, to day: ItineraryDay) async throws -> Activity {
        let userId = try await SupabaseManager.client.auth.session.user.id
        return try await ItineraryService.createActivity(CreateActivityPayload(
            dayId: day.id,
            title: place.name,
            description: place.note,
            locationName: place.address,
            latitude: place.latitude,
            longitude: place.longitude,
            startTime: nil,
            endTime: nil,
            category: place.category,
            costEstimate: nil,
            currency: nil,
            sortOrder: day.activities?.count ?? 0,
            createdBy: userId
        ))
    }
}
