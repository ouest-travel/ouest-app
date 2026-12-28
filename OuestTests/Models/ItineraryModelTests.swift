import UIKit
import Testing
import UIKit
import Foundation
@testable import Ouest

@Suite("Itinerary Models")
struct ItineraryModelTests {

    // MARK: - ActivityCategory

    @Test("ActivityCategory raw values match database enum strings")
    func categoryRawValues() {
        #expect(ActivityCategory.food.rawValue == "food")
        #expect(ActivityCategory.transport.rawValue == "transport")
        #expect(ActivityCategory.activity.rawValue == "activity")
        #expect(ActivityCategory.accommodation.rawValue == "accommodation")
        #expect(ActivityCategory.other.rawValue == "other")
    }

    @Test("ActivityCategory has labels for all cases")
    func categoryLabels() {
        #expect(ActivityCategory.food.label == "Food")
        #expect(ActivityCategory.transport.label == "Transport")
        #expect(ActivityCategory.activity.label == "Activity")
        // "Stay", not "Accommodation" — the long word hyphenates in the
        // 4-column category chip grid on Add Expense / Add Activity.
        #expect(ActivityCategory.accommodation.label == "Stay")
        #expect(ActivityCategory.other.label == "Other")
    }

    @Test("ActivityCategory has icons for all cases")
    func categoryIcons() {
        for category in ActivityCategory.allCases {
            #expect(!category.icon.isEmpty)
        }
    }

    // MARK: - Activity Time Formatting

    @Test("timeRangeText formats start and end correctly")
    func timeRangeBoth() {
        let activity = makeActivity(startTime: "09:00:00", endTime: "11:30:00")
        let text = activity.timeRangeText
        #expect(text != nil)
        #expect(text!.contains("9:00 AM"))
        #expect(text!.contains("11:30 AM"))
    }

    @Test("timeRangeText shows only start when no end time")
    func timeRangeStartOnly() {
        let activity = makeActivity(startTime: "14:00:00", endTime: nil)
        let text = activity.timeRangeText
        #expect(text != nil)
        #expect(text!.contains("2:00 PM"))
    }

    @Test("timeRangeText returns nil when no start time")
    func timeRangeNone() {
        let activity = makeActivity(startTime: nil, endTime: nil)
        #expect(activity.timeRangeText == nil)
    }

    // MARK: - Activity Coordinates

    @Test("hasCoordinates is true when both lat and lng are present")
    func hasCoords() {
        let activity = makeActivity(latitude: 41.4036, longitude: 2.1744)
        #expect(activity.hasCoordinates == true)
    }

    @Test("hasCoordinates is false when latitude is nil")
    func noLatitude() {
        let activity = makeActivity(latitude: nil, longitude: 2.1744)
        #expect(activity.hasCoordinates == false)
    }

    @Test("hasCoordinates is false when longitude is nil")
    func noLongitude() {
        let activity = makeActivity(latitude: 41.4036, longitude: nil)
        #expect(activity.hasCoordinates == false)
    }

    @Test("hasCoordinates is false when both are nil")
    func noCoords() {
        let activity = makeActivity(latitude: nil, longitude: nil)
        #expect(activity.hasCoordinates == false)
    }

    // MARK: - Activity Cost

    @Test("formattedCost formats USD correctly")
    func formattedCostUSD() {
        let activity = makeActivity(costEstimate: 25, currency: "USD")
        let text = activity.formattedCost
        #expect(text != nil)
        #expect(text!.contains("25"))
    }

    @Test("formattedCost returns nil for zero cost")
    func formattedCostZero() {
        let activity = makeActivity(costEstimate: 0, currency: "USD")
        #expect(activity.formattedCost == nil)
    }

    @Test("formattedCost returns nil for nil cost")
    func formattedCostNil() {
        let activity = makeActivity(costEstimate: nil, currency: nil)
        #expect(activity.formattedCost == nil)
    }

    // MARK: - ItineraryDay Display Title

    @Test("displayTitle shows 'Day N' when no custom title")
    func defaultDisplayTitle() {
        let day = makeDay(dayNumber: 3, title: nil, date: nil)
        #expect(day.displayTitle == "Day 3")
    }

    @Test("displayTitle shows custom title when present")
    func customDisplayTitle() {
        let day = makeDay(dayNumber: 1, title: "Arrival Day", date: nil)
        #expect(day.displayTitle == "Arrival Day")
    }

    @Test("displayTitle appends date when present")
    func displayTitleWithDate() {
        let day = makeDay(dayNumber: 1, title: nil, date: date(2025, 3, 15))
        let title = day.displayTitle
        #expect(title.contains("Day 1"))
        #expect(title.contains("Mar"))
        #expect(title.contains("15"))
    }

    @Test("displayTitle ignores empty string title")
    func emptyTitleFallback() {
        let day = makeDay(dayNumber: 2, title: "", date: nil)
        #expect(day.displayTitle == "Day 2")
    }

    // MARK: - ItineraryDay Sorted Activities

    @Test("sortedActivities orders by sortOrder")
    func sortedActivities() {
        let dayId = UUID()
        let day = makeDay(dayNumber: 1, activities: [
            Activity(dayId: dayId, title: "Third", sortOrder: 2),
            Activity(dayId: dayId, title: "First", sortOrder: 0),
            Activity(dayId: dayId, title: "Second", sortOrder: 1),
        ])
        let sorted = day.sortedActivities
        #expect(sorted[0].title == "First")
        #expect(sorted[1].title == "Second")
        #expect(sorted[2].title == "Third")
    }

    @Test("sortedActivities returns empty for nil activities")
    func sortedActivitiesNil() {
        let day = makeDay(dayNumber: 1, activities: nil)
        #expect(day.sortedActivities.isEmpty)
    }

    // MARK: - ItineraryDay Total Cost

    @Test("totalCost sums activity costs")
    func totalCost() {
        let dayId = UUID()
        let day = makeDay(dayNumber: 1, activities: [
            Activity(dayId: dayId, title: "A", costEstimate: 10, sortOrder: 0),
            Activity(dayId: dayId, title: "B", costEstimate: 25.5, sortOrder: 1),
            Activity(dayId: dayId, title: "C", sortOrder: 2), // no cost
        ])
        #expect(day.totalCost == 35.5)
    }

    @Test("totalCost is zero for no activities")
    func totalCostEmpty() {
        let day = makeDay(dayNumber: 1, activities: [])
        #expect(day.totalCost == 0)
    }

    // MARK: - Helpers

    private func makeActivity(
        startTime: String? = nil,
        endTime: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        costEstimate: Double? = nil,
        currency: String? = nil
    ) -> Activity {
        Activity(
            dayId: UUID(),
            title: "Test Activity",
            locationName: "Test Place",
            latitude: latitude,
            longitude: longitude,
            startTime: startTime,
            endTime: endTime,
            category: .activity,
            costEstimate: costEstimate,
            currency: currency,
            sortOrder: 0
        )
    }

    private func makeDay(
        dayNumber: Int,
        title: String? = nil,
        date: Date? = nil,
        activities: [Activity]? = nil
    ) -> ItineraryDay {
        ItineraryDay(
            tripId: UUID(),
            dayNumber: dayNumber,
            date: date,
            title: title,
            activities: activities
        )
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return Calendar.current.date(from: components)!
    }
}

@Suite("Days after a trip is shortened")
struct ShortenedTripDayTests {
    private func date(_ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day))!
    }

    private func day(_ number: Int, activities: [Activity]? = [], notes: String? = nil) -> ItineraryDay {
        ItineraryDay(tripId: UUID(), dayNumber: number, date: date(number), notes: notes, activities: activities)
    }

    /// Shortening a trip must never throw away something the group planned.
    @Test("Only blank days past the new length are removed")
    func keepsPlans() {
        let planned = Activity(dayId: UUID(), title: "Dinner")
        let days = [
            day(1),                          // blank but still in range
            day(2),
            day(3, activities: [planned]),   // extra with plans
            day(4, notes: "Checkout"),       // extra with notes
            day(5, activities: nil),         // extra, contents unknown
            day(6)                           // extra and blank
        ]
        let removed = ItineraryService.blankExtras(in: days, keeping: 2)
        #expect(removed.map(\.dayNumber) == [6])
    }

    /// Moving a booking to another date without telling anyone is worse than
    /// leaving it outside the trip.
    @Test("Plans left outside a shortened trip keep their dates")
    func plansKeepDates() {
        let dinner = [Activity(dayId: UUID(), title: "Dinner")]
        // Dec 1 to 6 cut to Dec 1 to 2, after blank days 3 to 5 are removed.
        let kept = [day(1), day(2), day(6, activities: dinner)]
        #expect(ItineraryService.layout(kept, firstDate: date(1), length: 2, previousEnd: date(6)) == [0, 1, 5])
        // Saving the trip again must not pull it in.
        #expect(ItineraryService.layout(kept, firstDate: date(1), length: 2, previousEnd: date(2)) == [0, 1, 5])
        // Lengthening it again leaves the 3rd to 5th free for new days.
        #expect(ItineraryService.layout(kept, firstDate: date(1), length: 6, previousEnd: date(2)) == [0, 1, 5])
    }

    @Test("Days inside the trip still run one after another")
    func insideDaysCloseGaps() {
        // Day 2 was deleted by hand.
        let days = [day(1), day(3), day(4)]
        #expect(ItineraryService.layout(days, firstDate: date(1), length: 4, previousEnd: date(4)) == [0, 1, 2])
    }

    @Test("The first and last trip days are inside, the next one is outside")
    func outsideBoundaries() {
        let trip = Trip(
            id: UUID(), createdBy: UUID(), title: "Tokyo", destination: "Japan",
            startDate: date(5), endDate: date(8),
            status: .planning, isPublic: false, createdAt: nil
        )
        #expect(!day(5).isOutside(trip))
        #expect(!day(8).isOutside(trip))
        #expect(day(9).isOutside(trip))
        #expect(day(4).isOutside(trip))
    }
}

@Suite("Mixed-currency totals and map pins")
struct CostTotalTests {
    private func activity(_ cost: Double, _ currency: String, place: String? = nil) -> Activity {
        Activity(dayId: UUID(), title: "Stop", locationName: place, costEstimate: cost, currency: currency)
    }

    /// Yen added to dollars one-for-one overstates a trip a hundredfold.
    @Test("Other currencies are converted, not added at face value")
    func converts() {
        let total = CostTotal([activity(9000, "JPY"), activity(10, "AUD")], in: "AUD", rates: ["JPY": 0.01])
        #expect(total.amount == 100)
        #expect(total.isConverted)
        #expect(total.unconverted.isEmpty)
    }

    @Test("Without a rate the amount stays in its own currency")
    func keepsUnconverted() {
        let total = CostTotal([activity(9000, "JPY"), activity(10, "AUD")], in: "AUD", rates: [:])
        #expect(total.amount == 10)
        #expect(total.unconverted == ["JPY": 9000])
        #expect(!total.isConverted)
    }

    @Test("A pin names the place, falling back to the title")
    func pinLabel() {
        #expect(activity(1, "JPY", place: "Abura Soba").pinLabel == "Abura Soba")
        #expect(activity(1, "JPY", place: " ").pinLabel == "Stop")
        // Quick Add stores the area here, the same for every stop in the city.
        #expect(activity(1, "JPY", place: "Shibuya, Tokyo, Japan").pinLabel == "Stop")
    }
}

@Suite("Photo uploads")
@MainActor
struct PhotoUploadTests {
    /// The buckets reject files over 5 MB, so a full-size camera photo has to
    /// shrink in pixels, not just in points on a 3x screen.
    @Test("A large photo is cut to 2000px and under the limit")
    func shrinks() throws {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 6000, height: 4000), format: format)
            .jpegData(withCompressionQuality: 1) { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 6000, height: 4000))
            }
        let out = try #require(StorageService.compressForUpload(big, maxDimension: 2000, maxSize: 4_000_000))
        let image = try #require(UIImage(data: out)?.cgImage)
        #expect(image.width == 2000)
        #expect(out.count <= 4_000_000)
    }
}

@Suite("My Pins and first-trip steps")
struct PinsAndTourTests {
    private func pin(_ name: String, city: String?, lat: Double? = nil, lon: Double? = nil) -> SavedPlace {
        SavedPlace(id: UUID(), name: name, city: city, latitude: lat, longitude: lon, category: .food)
    }

    /// Planning a Tokyo day should not lead with a restaurant in Lisbon.
    @Test("Nearby pins come first, pins without a location last")
    func nearest() {
        let pins = [pin("Lisbon", city: "Lisbon", lat: 38.7, lon: -9.1), pin("Unknown", city: nil),
                    pin("Boru", city: "Tokyo", lat: 35.6, lon: 139.7)]
        let sorted = SavedPlace.nearestFirst(pins, to: .init(latitude: 35.68, longitude: 139.76))
        #expect(sorted.map(\.name) == ["Boru", "Lisbon", "Unknown"])
    }

    @Test("Pins group by city with unplaced ones at the end")
    func grouped() {
        let groups = SavedPlace.groupedByCity([pin("a", city: nil), pin("b", city: "Tokyo"), pin("c", city: "Paris")])
        #expect(groups.map(\.city) == ["Paris", "Tokyo", "Other"])
    }

    /// Pinning a place again is how someone adds what they forgot to write down.
    @Test("Pinning a place again keeps both notes")
    func pinAgain() {
        var draft = SavedPlaceDraft(activity: Activity(dayId: UUID(), title: "Boru"), fallbackCity: "Tokyo")
        #expect(draft.note(addedTo: "Go early") == nil)
        draft.note = "Order the tonkotsu"
        #expect(draft.note(addedTo: nil) == "Order the tonkotsu")
        #expect(draft.note(addedTo: "Go early") == "Order the tonkotsu\nGo early")
        #expect(draft.note(addedTo: "Order the tonkotsu") == nil)
    }

    @Test("The same name in another city is a different place")
    func sameNameOtherCity() {
        let draft = SavedPlaceDraft(activity: Activity(dayId: UUID(), title: "Central Market"), fallbackCity: "Lisbon")
        #expect(draft.isSamePlace(as: pin("central market", city: "Lisbon")))
        #expect(!draft.isSamePlace(as: pin("Central Market", city: "Budapest")))
    }

    @Test("A step is done only when the account really has it")
    func steps() {
        let new = GettingStarted(tripCount: 0, hasActivity: false, largestCrew: 0, hasExpense: false)
        #expect(new.done.isEmpty)
        #expect(!new.isAvailable(.invite))
        let solo = GettingStarted(tripCount: 1, hasActivity: true, largestCrew: 1, hasExpense: false)
        #expect(solo.done == [.trip, .plan])
        #expect(GettingStarted(tripCount: 1, hasActivity: true, largestCrew: 2, hasExpense: true).isComplete)
    }

    /// An invited friend can't start a poll by default, so a step they have no
    /// way to finish must not hold the list open.
    @Test("Voting is only a step when there is a poll to vote in")
    func guestSteps() {
        func guest(poll: Bool, voted: Bool, packed: Bool = true, passport: Bool = true) -> GettingStarted {
            GettingStarted(joinedTrip: "Lisbon", hasOpenPoll: poll, hasVoted: voted, hasPacked: packed, hasPassport: passport)
        }
        let fresh = guest(poll: false, voted: false, packed: false, passport: false)
        #expect(fresh.steps == [.join, .pack, .passport])
        #expect(fresh.done == [.join])

        #expect(guest(poll: false, voted: false).isComplete)
        #expect(!guest(poll: true, voted: false).isComplete)
        // The poll they voted in has closed: the tick they earned stays.
        #expect(guest(poll: false, voted: true).done.contains(.vote))
        #expect(guest(poll: false, voted: true).isComplete)
    }
}

@Suite("Sign-up profile")
@MainActor
struct ProfileSetupTests {
    /// Name, username and an interest are required; each must block on its own.
    @Test("Each missing required field blocks its step")
    func required() {
        let full = ProfileSetup(name: "Ada", handle: "ada_l", interestCount: 1)
        #expect(ProfileSetup.Step.allCases.allSatisfy { full.missing($0).isEmpty })

        var p = full; p.name = "  "
        #expect(p.missing(.identity) == ["display name"])
        p = full; p.handle = "a!"
        #expect(p.missing(.identity).count == 1)
        p = full; p.interestCount = 0
        #expect(!p.missing(.interests).isEmpty)
    }
}
