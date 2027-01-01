import Foundation
import Supabase

/// Handles all itinerary-related Supabase operations
enum ItineraryService {

    // MARK: - Days

    /// Fetch all itinerary days for a trip, with nested activities
    static func fetchDays(tripId: UUID) async throws -> [ItineraryDay] {
        try await SupabaseManager.client
            .from("itinerary_days")
            .select("*, activities:itinerary_activities(*)")
            .eq("trip_id", value: tripId)
            .order("day_number")
            .execute()
            .value
    }

    /// Create a single itinerary day
    static func createDay(_ payload: CreateDayPayload) async throws -> ItineraryDay {
        try await SupabaseManager.client
            .from("itinerary_days")
            .insert(payload)
            .select("*, activities:itinerary_activities(*)")
            .single()
            .execute()
            .value
    }

    /// Batch-create days (for auto-generation from trip date range)
    static func createDays(_ payloads: [CreateDayPayload]) async throws -> [ItineraryDay] {
        try await SupabaseManager.client
            .from("itinerary_days")
            .insert(payloads)
            .select("*, activities:itinerary_activities(*)")
            .order("day_number")
            .execute()
            .value
    }

    /// Update a day's title/notes
    static func updateDay(id: UUID, _ payload: UpdateDayPayload) async throws -> ItineraryDay {
        try await SupabaseManager.client
            .from("itinerary_days")
            .update(payload)
            .eq("id", value: id)
            .select("*, activities:itinerary_activities(*)")
            .single()
            .execute()
            .value
    }

    /// Update a day's date in isolation (used when the user edits a single
    /// day's date or when `syncDayDatesToTrip` shifts the whole range).
    @discardableResult
    static func updateDayDate(id: UUID, date: Date?) async throws -> ItineraryDay {
        try await SupabaseManager.client
            .from("itinerary_days")
            .update(UpdateDayDatePayload(date: date))
            .eq("id", value: id)
            .select("*, activities:itinerary_activities(*)")
            .single()
            .execute()
            .value
    }

    /// Delete a day (cascades to its activities)
    static func deleteDay(id: UUID) async throws {
        try await SupabaseManager.client
            .from("itinerary_days")
            .delete()
            .eq("id", value: id)
            .execute()
    }

    // MARK: - Auto-Generate Days

    /// Generate itinerary days from a trip's date range (one day per date, inclusive).
    /// Safe to call when days already exist — caller should check first.
    @discardableResult
    static func generateDaysForTrip(
        tripId: UUID,
        startDate: Date,
        endDate: Date
    ) async throws -> [ItineraryDay] {
        let calendar = Calendar.current
        var payloads: [CreateDayPayload] = []
        var current = calendar.startOfDay(for: startDate)
        let end = calendar.startOfDay(for: endDate)
        var dayNumber = 1

        while current <= end {
            payloads.append(CreateDayPayload(
                tripId: tripId,
                dayNumber: dayNumber,
                date: current,
                title: nil,
                notes: nil
            ))
            dayNumber += 1
            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }

        guard !payloads.isEmpty else { return [] }
        return try await createDays(payloads)
    }

    /// Re-align existing itinerary days to a (possibly new) trip date range.
    /// - No existing days: generate the full range.
    /// - Existing days: placed by `layout`, which keeps plans outside the trip
    ///   on their own dates.
    /// - Dates in the range that have no day: add one.
    /// - New range shorter: keep extra days that have content (we don't delete
    ///   plans because the trip got shorter). With `removingBlankExtras`, drop
    ///   the extra days that have none.
    /// Returns how many days with content now fall after the trip ends.
    @discardableResult
    static func syncDayDatesToTrip(
        tripId: UUID,
        startDate: Date,
        endDate: Date,
        previousEnd: Date? = nil,
        removingBlankExtras: Bool = false
    ) async throws -> Int {
        let calendar = Calendar.current
        let startDay = calendar.startOfDay(for: startDate)
        let endDay = calendar.startOfDay(for: endDate)

        let fetched = try await fetchDays(tripId: tripId).sorted { $0.dayNumber < $1.dayNumber }
        let totalDaysInRange = (calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0) + 1
        if fetched.isEmpty {
            _ = try await generateDaysForTrip(
                tripId: tripId,
                startDate: startDate,
                endDate: endDate
            )
            return 0
        }

        let blanks = removingBlankExtras ? blankExtras(in: fetched, keeping: totalDaysInRange) : []
        let existing = fetched.filter { day in !blanks.contains { $0.id == day.id } }
        let offsets = layout(existing, firstDate: fetched.first?.date, length: totalDaysInRange, previousEnd: previousEnd)
        let missing = (0..<max(0, totalDaysInRange)).filter { !offsets.contains($0) }
        let order = (offsets + missing).sorted()

        for day in blanks { try await deleteDay(id: day.id) }

        // `UNIQUE (trip_id, day_number)`: numbers going down are changed first
        // to last and numbers going up last to first, so each one moves into a
        // number that is already free.
        let renumbered = zip(existing, offsets).compactMap { day, offset -> (day: ItineraryDay, number: Int)? in
            guard let index = order.firstIndex(of: offset), day.dayNumber != index + 1 else { return nil }
            return (day, index + 1)
        }
        let down = renumbered.filter { $0.number < $0.day.dayNumber }
        let up = renumbered.filter { $0.number > $0.day.dayNumber }.reversed()
        for change in down + up {
            try await SupabaseManager.client
                .from("itinerary_days")
                .update(["day_number": change.number])
                .eq("id", value: change.day.id)
                .execute()
        }

        for (day, offset) in zip(existing, offsets) {
            guard let newDate = calendar.date(byAdding: .day, value: offset, to: startDay) else { continue }
            if day.date.map({ calendar.isDate($0, inSameDayAs: newDate) }) != true {
                _ = try await updateDayDate(id: day.id, date: newDate)
            }
        }

        let newDays = missing.compactMap { offset -> CreateDayPayload? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: startDay),
                  let index = order.firstIndex(of: offset) else { return nil }
            return CreateDayPayload(tripId: tripId, dayNumber: index + 1, date: date, title: nil, notes: nil)
        }
        if !newDays.isEmpty {
            _ = try await createDays(newDays)
        }

        return zip(existing, offsets).filter { $0.1 >= totalDaysInRange && !$0.0.isBlank }.count
    }

    /// Where each day lands, counted in days from the trip's start.
    ///
    /// Days run one after another by position, so gaps close up. The exception
    /// is a day with plans after the trip ends, now or before this change: it
    /// keeps its distance from the start, because a dinner booked for the 6th
    /// is still on the 6th when the trip is cut short on the 2nd.
    ///
    /// `firstDate` is the first day's date before the change.
    static func layout(_ days: [ItineraryDay], firstDate: Date?, length: Int, previousEnd: Date?) -> [Int] {
        let calendar = Calendar.current
        var next = 0
        return days.map { day in
            var offset = next
            let wasOutside = if let date = day.date, let previousEnd {
                calendar.compare(date, to: previousEnd, toGranularity: .day) == .orderedDescending
            } else {
                false
            }
            if next >= length || wasOutside, let date = day.date, let firstDate {
                let distance = calendar.dateComponents(
                    [.day], from: calendar.startOfDay(for: firstDate), to: calendar.startOfDay(for: date)
                ).day ?? next
                offset = max(next, distance)
            }
            next = offset + 1
            return offset
        }
    }

    /// Days past the new length of the trip that have nothing in them.
    static func blankExtras(in days: [ItineraryDay], keeping count: Int) -> [ItineraryDay] {
        days.sorted { $0.dayNumber < $1.dayNumber }.dropFirst(max(0, count)).filter(\.isBlank)
    }

    /// Re-parent activities, placing them after what the target day already has.
    static func moveActivities(_ activities: [Activity], to dayId: UUID, startingAt sortOrder: Int) async throws {
        for (offset, activity) in activities.enumerated() {
            struct Move: Encodable {
                let day_id: UUID
                let sort_order: Int
            }
            try await SupabaseManager.client
                .from("itinerary_activities")
                .update(Move(day_id: dayId, sort_order: sortOrder + offset))
                .eq("id", value: activity.id)
                .execute()
        }
    }

    /// Close the `dayNumber` gap left by a deleted day so titles stay "Day 1,
    /// 2, 3" and date sync keeps mapping by position. Walks ascending so each
    /// decrement moves into a number that was just freed — no UNIQUE collision.
    static func renumberDays(after deletedNumber: Int, in days: [ItineraryDay]) async throws -> [ItineraryDay] {
        let shifted = days
            .filter { $0.dayNumber > deletedNumber }
            .sorted { $0.dayNumber < $1.dayNumber }
        var updated = days
        for day in shifted {
            let newNumber = day.dayNumber - 1
            try await SupabaseManager.client
                .from("itinerary_days")
                .update(["day_number": newNumber])
                .eq("id", value: day.id)
                .execute()
            if let i = updated.firstIndex(where: { $0.id == day.id }) {
                updated[i].dayNumber = newNumber
            }
        }
        return updated
    }

    // MARK: - Activities

    /// Create an activity
    static func createActivity(_ payload: CreateActivityPayload) async throws -> Activity {
        try await SupabaseManager.client
            .from("itinerary_activities")
            .insert(payload)
            .select()
            .single()
            .execute()
            .value
    }

    /// Update an activity
    static func updateActivity(id: UUID, _ payload: UpdateActivityPayload) async throws -> Activity {
        try await SupabaseManager.client
            .from("itinerary_activities")
            .update(payload)
            .eq("id", value: id)
            .select()
            .single()
            .execute()
            .value
    }

    /// Delete an activity
    static func deleteActivity(id: UUID) async throws {
        try await SupabaseManager.client
            .from("itinerary_activities")
            .delete()
            .eq("id", value: id)
            .execute()
    }

    /// Numbers to park days on while they swap places. A trip can't have two
    /// days with the same number, even for a moment, so a day can't move
    /// straight into a number that another day still has.
    static func parkingNumbers(for dayNumbers: [Int]) -> [Int] {
        let highest = dayNumbers.max() ?? 0
        return dayNumbers.indices.map { highest + $0 + 1 }
    }

    /// Batch-update dayNumber and date for reordering days
    static func reorderDays(_ updates: [(id: UUID, dayNumber: Int, date: Date?)]) async throws {
        for (update, parked) in zip(updates, parkingNumbers(for: updates.map(\.dayNumber))) {
            try await SupabaseManager.client
                .from("itinerary_days")
                .update(["day_number": parked])
                .eq("id", value: update.id)
                .execute()
        }
        for update in updates {
            let payload = UpdateDayOrderPayload(dayNumber: update.dayNumber, date: update.date)
            try await SupabaseManager.client
                .from("itinerary_days")
                .update(payload)
                .eq("id", value: update.id)
                .execute()
        }
    }

    /// Batch-update sort_order for reordering activities within a day
    static func reorderActivities(_ updates: [(id: UUID, sortOrder: Int)]) async throws {
        for update in updates {
            try await SupabaseManager.client
                .from("itinerary_activities")
                .update(["sort_order": update.sortOrder])
                .eq("id", value: update.id)
                .execute()
        }
    }
}
