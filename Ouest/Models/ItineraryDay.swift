import Foundation
import SwiftUI

// MARK: - Itinerary Day

struct ItineraryDay: Codable, Identifiable, Sendable {
    let id: UUID
    let tripId: UUID
    var dayNumber: Int
    var date: Date?
    var title: String?
    var notes: String?
    let createdAt: Date?
    var updatedAt: Date?

    /// Joined activities (populated via Supabase nested select)
    var activities: [Activity]?

    enum CodingKeys: String, CodingKey {
        case id, date, title, notes, activities
        case tripId = "trip_id"
        case dayNumber = "day_number"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    // MARK: - Custom Decoder (handles optional nested activities)

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        tripId = try container.decode(UUID.self, forKey: .tripId)
        dayNumber = try container.decode(Int.self, forKey: .dayNumber)
        date = try container.decodeIfPresent(Date.self, forKey: .date)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        activities = try? container.decode([Activity].self, forKey: .activities)
    }

    // MARK: - Memberwise Init (tests + previews)

    init(
        id: UUID = UUID(), tripId: UUID, dayNumber: Int, date: Date? = nil,
        title: String? = nil, notes: String? = nil, activities: [Activity]? = nil,
        createdAt: Date? = nil, updatedAt: Date? = nil
    ) {
        self.id = id; self.tripId = tripId; self.dayNumber = dayNumber
        self.date = date; self.title = title; self.notes = notes
        self.activities = activities; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    // MARK: - Computed Properties

    /// Display title: "Day 1 · Mar 15" or custom title or just "Day N"
    var displayTitle: String {
        let base = (title?.isEmpty == false) ? title! : "Day \(dayNumber)"
        if let date {
            return "\(base) \u{00B7} \(date.formatted_MMMd)"
        }
        return base
    }

    /// Activities sorted by sort_order
    var sortedActivities: [Activity] {
        (activities ?? []).sorted { $0.sortOrder < $1.sortOrder }
    }

    /// Total estimated cost for all activities in this day
    var totalCost: Double {
        (activities ?? []).compactMap(\.costEstimate).reduce(0, +)
    }

    /// Number of activities with map coordinates
    var activitiesWithCoordinatesCount: Int {
        (activities ?? []).filter(\.hasCoordinates).count
    }

    /// True when the day is dated before the trip starts or after it ends,
    /// which happens when the dates are shortened and the day has plans.
    func isOutside(_ trip: Trip, calendar: Calendar = .current) -> Bool {
        guard let date, let start = trip.startDate, let end = trip.endDate else { return false }
        return calendar.compare(date, to: start, toGranularity: .day) == .orderedAscending
            || calendar.compare(date, to: end, toGranularity: .day) == .orderedDescending
    }

    /// Nothing the group would miss. Activities that failed to load (`nil`)
    /// count as content, so an unknown day is never removed.
    var isBlank: Bool {
        activities?.isEmpty == true && (title ?? "").isEmpty && (notes ?? "").isEmpty
    }

    /// Color for the day's route on the map (cycles through 8-color palette by dayNumber)
    var routeColor: Color {
        let palette: [UInt] = [
            0x2563EB, // brand blue (Day 1)
            0xF97316, // orange (Day 2)
            0xA855F7, // purple (Day 3)
            0x14B8A6, // teal (Day 4)
            0xEC4899, // pink (Day 5)
            0xF59E0B, // amber (Day 6)
            0x06B6D4, // cyan (Day 7)
            0x8B5CF6  // violet (Day 8)
        ]
        let index = max(0, dayNumber - 1) % palette.count
        return Color(hex: palette[index])
    }
}

// MARK: - Create Day Payload

struct CreateDayPayload: Codable, Sendable {
    let tripId: UUID
    let dayNumber: Int
    let date: Date?
    let title: String?
    let notes: String?

    enum CodingKeys: String, CodingKey {
        case date, title, notes
        case tripId = "trip_id"
        case dayNumber = "day_number"
    }
}

// MARK: - Update Day Payload

struct UpdateDayPayload: Codable, Sendable {
    var title: String?
    var notes: String?
}

/// Narrow payload for shifting just a day's date. Separate from
/// `UpdateDayPayload` so a date edit doesn't accidentally null out title/notes
/// via Codable's default nil-encodes-as-null behavior.
struct UpdateDayDatePayload: Codable, Sendable {
    let date: Date?
}

// MARK: - Update Day Order Payload (for reordering)

struct UpdateDayOrderPayload: Codable, Sendable {
    let dayNumber: Int
    let date: Date?

    enum CodingKeys: String, CodingKey {
        case dayNumber = "day_number"
        case date
    }
}

// MARK: - Cost totals

/// A sum of activity costs in one display currency. Anything without an
/// exchange rate stays in its own currency rather than being added as if equal.
struct CostTotal: Equatable {
    var amount: Double = 0
    var unconverted: [String: Double] = [:]
    var isConverted = false

    /// `rates` maps a currency code to the value of one unit in `currency`.
    init(_ activities: [Activity], in currency: String, rates: [String: Double]) {
        for activity in activities {
            guard let cost = activity.costEstimate, cost > 0 else { continue }
            let code = activity.currency ?? "USD"
            if code == currency {
                amount += cost
            } else if let rate = rates[code] {
                amount += cost * rate
                isConverted = true
            } else {
                unconverted[code, default: 0] += cost
            }
        }
    }

    var isZero: Bool { amount == 0 && unconverted.isEmpty }

    /// "≈ A$95.00" when converted; "A$20.00 + JP¥9,000" when a rate is missing.
    func text(in currency: String) -> String {
        func money(_ value: Double, _ code: String) -> String {
            value.formatted(.currency(code: code))
        }
        var parts: [String] = []
        if amount > 0 { parts.append((isConverted ? "≈ " : "") + money(amount, currency)) }
        parts += unconverted.sorted { $0.key < $1.key }.map { money($0.value, $0.key) }
        return parts.joined(separator: " + ")
    }
}
