import Foundation
import Observation
import MapKit

/// Manages the itinerary for a single trip (days + activities)
@MainActor @Observable
final class ItineraryViewModel {

    // MARK: - State

    var days: [ItineraryDay] = []
    var isLoading = false
    var isSaving = false
    // Typed error surface — brief §View-model change.

    var failure: OuestError?
    /// For an action that failed while the itinerary itself is fine. `failure`
    /// replaces the whole screen.
    var toast: OuestToast?

    var failureDetail: String?

    // MARK: - Navigation State

    var selectedDay: ItineraryDay?
    var showAddActivity = false
    var editingActivity: Activity?
    var showMap = false
    var showQuickAdd = false
    var quickAddTargetDay: ItineraryDay?

    // MARK: - Map View State

    /// Day filter on the map view. nil = show all days
    var selectedDayFilter: ItineraryDay?

    /// Whether to draw connecting trail lines between stops on the map
    var showMapTrails = true

    /// Most recently created day id — the list view watches this to auto-scroll
    /// and briefly highlight the new row. Cleared after the highlight fades so
    /// the user knows their tap landed (silent append at the bottom of a long
    /// list felt broken).
    var lastAddedDayId: UUID?

    // MARK: - AI Itinerary State

    /// Which AI flow is currently running, if any. Used to restore the right
    /// sheet when the user minimizes generation and taps the floating banner.
    enum AIRunMode: Hashable {
        case generate
        case importing
    }

    var isGeneratingAI = false
    var aiError: String?
    var showAIGenerate = false
    var showAIImport = false
    /// Set when an AI run starts; cleared when the run completes. Survives
    /// the sheet being dismissed mid-flight (minimize).
    var lastAIMode: AIRunMode?

    // MARK: - Activity Form Fields

    var activityTitle = ""
    var activityDescription = ""
    var activityLocationName = ""
    var activityLatitude: Double?
    var activityLongitude: Double?
    var activityStartTime = Date()
    var activityEndTime = Date()
    var hasStartTime = false
    var hasEndTime = false
    var activityCategory: ActivityCategory = .activity
    var activityCostText = ""
    var activityCurrency = "USD"
    var hasCost = false

    // MARK: - Place Search

    var searchQuery = ""
    var searchResults: [MKMapItem] = []
    var isSearching = false

    // MARK: - Trip Reference

    let trip: Trip
    private var currentUserId: UUID?
    /// The latest day reorder being saved. Anything else that reads or changes
    /// day numbers waits for it.
    private var reorderTask: Task<Void, Never>?

    init(trip: Trip) {
        self.trip = trip
    }

    // MARK: - Computed

    var isActivityFormValid: Bool {
        !activityTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var allActivitiesWithCoordinates: [(day: ItineraryDay, activity: Activity)] {
        days.flatMap { day in
            day.sortedActivities
                .filter(\.hasCoordinates)
                .map { (day: day, activity: $0) }
        }
    }

    /// Days that have at least one activity with coordinates — used for filter chips
    var daysWithCoordinates: [ItineraryDay] {
        days.filter { $0.activitiesWithCoordinatesCount > 0 }
    }

    /// Totals are shown in the trip's budget currency, else the phone's.
    var displayCurrency: String {
        trip.currency ?? Locale.current.currency?.identifier ?? "USD"
    }

    /// Value of one unit of each activity currency in `displayCurrency`.
    var exchangeRates: [String: Double] = [:]

    func costTotal(_ activities: [Activity]) -> CostTotal {
        CostTotal(activities, in: displayCurrency, rates: exchangeRates)
    }

    var tripCostTotal: CostTotal {
        costTotal(days.flatMap { $0.activities ?? [] })
    }

    /// Best effort: a currency with no rate is listed separately in totals.
    func loadExchangeRates() async {
        let target = displayCurrency
        let codes = Set(days.flatMap { $0.activities ?? [] }.compactMap {
            $0.costEstimate == nil ? nil : ($0.currency ?? "USD")
        })
        for code in codes where code != target && exchangeRates[code] == nil {
            exchangeRates[code] = try? await CurrencyService.fetchRate(from: code, to: target)
        }
    }

    var totalEstimatedCost: Double {
        days.reduce(0) { $0 + $1.totalCost }
    }

    // MARK: - Load Itinerary

    func loadItinerary() async {
        await reorderTask?.value
        isLoading = days.isEmpty
        failure = nil

        failureDetail = nil

        do {
            currentUserId = try await SupabaseManager.client.auth.session.user.id
            let fetched = try await ItineraryService.fetchDays(tripId: trip.id)

            if fetched.isEmpty, let start = trip.startDate, let end = trip.endDate {
                // Auto-generate days from trip date range (lazy fallback)
                days = try await ItineraryService.generateDaysForTrip(
                    tripId: trip.id,
                    startDate: start,
                    endDate: end
                )
            } else {
                days = fetched
            }
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
        }

        isLoading = false
        await loadExchangeRates()
    }

    /// Manually generate days from trip dates (called from empty state button)
    func generateDaysFromTripDates() async {
        guard let start = trip.startDate, let end = trip.endDate else { return }
        isLoading = true
        failure = nil

        failureDetail = nil

        do {
            days = try await ItineraryService.generateDaysForTrip(
                tripId: trip.id,
                startDate: start,
                endDate: end
            )
            HapticFeedback.success()
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
            HapticFeedback.error()
        }

        isLoading = false
    }

    // MARK: - Day CRUD

    func addDay() async {
        isSaving = true
        await reorderTask?.value
        let nextNumber = (days.map(\.dayNumber).max() ?? 0) + 1

        // If trip has dates, calculate the date for this new day
        var dayDate: Date?
        if let start = trip.startDate {
            dayDate = Calendar.current.date(byAdding: .day, value: nextNumber - 1, to: start)
            // Plans kept after a shortened trip can sit later than their number.
            if let last = days.compactMap(\.date).max(),
               let dayAfter = Calendar.current.date(byAdding: .day, value: 1, to: last) {
                dayDate = max(dayDate ?? dayAfter, dayAfter)
            }
        }

        do {
            let payload = CreateDayPayload(
                tripId: trip.id,
                dayNumber: nextNumber,
                date: dayDate,
                title: nil,
                notes: nil
            )
            let day = try await ItineraryService.createDay(payload)
            days.append(day)
            lastAddedDayId = day.id
            HapticFeedback.success()
            // Clear the marker after the scroll + highlight has had time to
            // play so subsequent re-renders don't re-trigger the animation.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                if lastAddedDayId == day.id { lastAddedDayId = nil }
            }
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
            HapticFeedback.error()
        }
        isSaving = false
    }

    func updateDay(_ day: ItineraryDay, title: String?, notes: String?) async {
        let payload = UpdateDayPayload(title: title, notes: notes)
        do {
            let updated = try await ItineraryService.updateDay(id: day.id, payload)
            if let index = days.firstIndex(where: { $0.id == day.id }) {
                days[index] = updated
            }
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
        }
    }

    func deleteDay(_ day: ItineraryDay) async {
        await reorderTask?.value
        // A reorder may have renumbered it since it was picked.
        let day = days.first { $0.id == day.id } ?? day
        do {
            try await ItineraryService.deleteDay(id: day.id)
            days.removeAll { $0.id == day.id }
            days = try await ItineraryService.renumberDays(after: day.dayNumber, in: days)
            HapticFeedback.success()
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
            HapticFeedback.error()
        }
    }

    /// Days inside the trip's dates, as targets for moving plans back in.
    var daysWithinTrip: [ItineraryDay] {
        days.filter { !$0.isOutside(trip) }.sorted { $0.dayNumber < $1.dayNumber }
    }

    func moveActivities(from source: ItineraryDay, to target: ItineraryDay) async {
        let nextOrder = (target.sortedActivities.last?.sortOrder ?? -1) + 1
        var didMove = true
        do {
            try await ItineraryService.moveActivities(source.sortedActivities, to: target.id, startingAt: nextOrder)
            HapticFeedback.success()
        } catch {
            didMove = false
            HapticFeedback.error()
        }
        // Reload either way: a partial move should show where things landed.
        await loadItinerary()
        if !didMove { toast = .failure("Couldn't move everything. Check both days and try again.") }
    }

    // MARK: - Activity Form Lifecycle

    func resetActivityForm() {
        activityTitle = ""
        activityDescription = ""
        activityLocationName = ""
        activityLatitude = nil
        activityLongitude = nil
        activityStartTime = Date()
        activityEndTime = Date()
        hasStartTime = false
        hasEndTime = false
        activityCategory = .activity
        activityCostText = ""
        activityCurrency = displayCurrency
        hasCost = false
        editingActivity = nil
        searchQuery = ""
        searchResults = []
    }

    func populateFormFromActivity(_ activity: Activity) {
        editingActivity = activity
        activityTitle = activity.title
        activityDescription = activity.description ?? ""
        activityLocationName = activity.locationName ?? ""
        activityLatitude = activity.latitude
        activityLongitude = activity.longitude
        activityCategory = activity.category
        activityCostText = activity.costEstimate.map { String(format: "%.0f", $0) } ?? ""
        activityCurrency = activity.currency ?? "USD"
        hasCost = activity.costEstimate != nil && activity.costEstimate! > 0
        hasStartTime = activity.startTime != nil
        hasEndTime = activity.endTime != nil
        if let t = activity.startTime { activityStartTime = parseTimeString(t) ?? Date() }
        if let t = activity.endTime { activityEndTime = parseTimeString(t) ?? Date() }
    }

    // MARK: - Activity CRUD

    func saveActivity(forDay day: ItineraryDay) async -> Bool {
        guard let userId = currentUserId else { return false }
        isSaving = true

        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm:ss"

        let startTimeStr = hasStartTime ? timeFormatter.string(from: activityStartTime) : nil
        let endTimeStr = hasEndTime ? timeFormatter.string(from: activityEndTime) : nil
        let trimmedTitle = activityTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            if let editing = editingActivity {
                // Update existing
                let payload = UpdateActivityPayload(
                    title: trimmedTitle,
                    description: activityDescription.isEmpty ? nil : activityDescription,
                    locationName: activityLocationName.isEmpty ? nil : activityLocationName,
                    latitude: activityLatitude,
                    longitude: activityLongitude,
                    startTime: startTimeStr,
                    endTime: endTimeStr,
                    category: activityCategory,
                    costEstimate: hasCost ? Double(activityCostText) : nil,
                    currency: hasCost ? activityCurrency : nil,
                    nullFields: clearedActivityFields()
                )
                let updated = try await ItineraryService.updateActivity(id: editing.id, payload)
                updateActivityInDay(day.id, activity: updated)
            } else {
                // Create new
                let existingCount = days.first(where: { $0.id == day.id })?.activities?.count ?? 0
                let payload = CreateActivityPayload(
                    dayId: day.id,
                    title: trimmedTitle,
                    description: activityDescription.isEmpty ? nil : activityDescription,
                    locationName: activityLocationName.isEmpty ? nil : activityLocationName,
                    latitude: activityLatitude,
                    longitude: activityLongitude,
                    startTime: startTimeStr,
                    endTime: endTimeStr,
                    category: activityCategory,
                    costEstimate: hasCost ? Double(activityCostText) : nil,
                    currency: hasCost ? activityCurrency : nil,
                    sortOrder: existingCount,
                    createdBy: userId
                )
                let created = try await ItineraryService.createActivity(payload)
                appendActivityToDay(day.id, activity: created)
            }
            HapticFeedback.success()
            isSaving = false
            return true
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
            HapticFeedback.error()
            isSaving = false
            return false
        }
    }

    /// What the form leaves empty, so saving removes the old value.
    func clearedActivityFields() -> [UpdateActivityPayload.CodingKeys] {
        var cleared: [UpdateActivityPayload.CodingKeys] = []
        if activityDescription.isEmpty { cleared.append(.description) }
        if activityLocationName.isEmpty { cleared.append(.locationName) }
        if activityLatitude == nil || activityLongitude == nil { cleared += [.latitude, .longitude] }
        if !hasStartTime { cleared.append(.startTime) }
        if !hasEndTime { cleared.append(.endTime) }
        // Text that isn't a number keeps the old cost rather than wiping it.
        if !hasCost || activityCostText.trimmingCharacters(in: .whitespaces).isEmpty {
            cleared.append(.costEstimate)
        }
        return cleared
    }

    func deleteActivity(_ activity: Activity, fromDay dayId: UUID) async {
        do {
            try await ItineraryService.deleteActivity(id: activity.id)
            if let dayIndex = days.firstIndex(where: { $0.id == dayId }) {
                days[dayIndex].activities?.removeAll { $0.id == activity.id }
            }
            HapticFeedback.success()
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
        }
    }

    // MARK: - Reorder

    func moveActivities(inDay dayId: UUID, from source: IndexSet, to destination: Int) {
        guard let dayIndex = days.firstIndex(where: { $0.id == dayId }) else { return }

        // Sort first so we're operating on the displayed order
        var sorted = days[dayIndex].sortedActivities
        sorted.move(fromOffsets: source, toOffset: destination)

        // Update local state with new sort orders
        for (index, var activity) in sorted.enumerated() {
            activity.sortOrder = index
            sorted[index] = activity
        }
        days[dayIndex].activities = sorted

        // Persist in background
        let updates = sorted.enumerated().map { (index, act) in
            (id: act.id, sortOrder: index)
        }
        Task {
            try? await ItineraryService.reorderActivities(updates)
        }

        HapticFeedback.selection()
    }

    // MARK: - My Pins

    func addPin(_ place: SavedPlace, toDay day: ItineraryDay) async -> Bool {
        do {
            let current = days.first { $0.id == day.id } ?? day
            let created = try await SavedPlaceService.add(place, to: current)
            if let index = days.firstIndex(where: { $0.id == day.id }) {
                days[index].activities = (days[index].activities ?? []) + [created]
            }
            HapticFeedback.success()
            return true
        } catch {
            HapticFeedback.error()
            return false
        }
    }

    // MARK: - Quick-Add from Search

    /// Instantly create an activity from a map search result — no full form needed.
    func quickAddActivity(from mapItem: MKMapItem, toDay day: ItineraryDay) async -> Bool {
        guard let userId = currentUserId else { return false }
        let name = mapItem.name ?? "Unnamed Place"
        let coord = mapItem.placemark.coordinate
        let category = ActivityCategory.from(pointOfInterest: mapItem.pointOfInterestCategory)
        let existingCount = days.first(where: { $0.id == day.id })?.activities?.count ?? 0

        do {
            let payload = CreateActivityPayload(
                dayId: day.id,
                title: name,
                description: nil,
                locationName: mapItem.placemark.formattedAddress,
                latitude: coord.latitude,
                longitude: coord.longitude,
                startTime: nil,
                endTime: nil,
                category: category,
                costEstimate: nil,
                currency: nil,
                sortOrder: existingCount,
                createdBy: userId
            )
            let created = try await ItineraryService.createActivity(payload)
            appendActivityToDay(day.id, activity: created)
            HapticFeedback.success()
            return true
        } catch {
            HapticFeedback.error()
            return false
        }
    }

    // MARK: - Reorder Days

    func moveDays(from source: IndexSet, to destination: Int) {
        // The dates stay where they are and the days move between them, so a
        // gap before plans kept after the trip isn't closed up.
        let dates = days.compactMap(\.date)
        let hasAllDates = dates.count == days.count
        days.move(fromOffsets: source, toOffset: destination)

        // Reassign dayNumber (1-indexed) and recalculate dates
        let calendar = Calendar.current

        for i in days.indices {
            days[i].dayNumber = i + 1
            if hasAllDates {
                days[i].date = dates[i]
            } else if let start = trip.startDate {
                days[i].date = calendar.date(byAdding: .day, value: i, to: calendar.startOfDay(for: start))
            }
        }

        // Persist in background
        let updates = days.map { (id: $0.id, dayNumber: $0.dayNumber, date: $0.date) }
        let previous = reorderTask
        reorderTask = Task {
            // One move at a time: two at once could claim the same number.
            await previous?.value
            do {
                try await ItineraryService.reorderDays(updates)
            } catch {
                HapticFeedback.error()
                toast = .failure("Couldn't save the new order. Try again.")
                // Show the order that was really saved.
                if let saved = try? await ItineraryService.fetchDays(tripId: trip.id) { days = saved }
            }
        }

        HapticFeedback.selection()
    }

    // MARK: - AI Itinerary

    /// Calls the AI Edge Function to generate a full itinerary, then reloads.
    /// Returns true on success so the calling view can dismiss itself.
    @discardableResult
    func generateAIItinerary(preferences: TripPreferences) async -> Bool {
        guard let userId = currentUserId else {
            aiError = "Sign in required."
            return false
        }
        guard let startDate = trip.startDate, let endDate = trip.endDate else {
            aiError = "Trip dates are required for AI generation. Edit your trip and add start/end dates."
            return false
        }

        lastAIMode = .generate
        isGeneratingAI = true
        aiError = nil
        // Promote the run to the app-wide coordinator so the floating bubble
        // can surface above the tab bar regardless of which tab the user is
        // looking at.
        AIRunCoordinator.shared.start(
            tripId: trip.id,
            tripTitle: trip.title,
            mode: .generate
        )

        do {
            _ = try await AIItineraryService.generateItinerary(
                tripId: trip.id,
                userId: userId,
                destination: trip.destination,
                startDate: startDate,
                endDate: endDate,
                preferences: preferences
            )
            // Refresh from DB to pick up the newly inserted days + activities.
            await loadItinerary()
            HapticFeedback.success()
            isGeneratingAI = false
            AIRunCoordinator.shared.finishSuccess()
            return true
        } catch {
            aiError = error.localizedDescription
            HapticFeedback.error()
            isGeneratingAI = false
            AIRunCoordinator.shared.finishError(error.localizedDescription)
            return false
        }
    }

    /// Imports an itinerary from pasted text or a URL (TikTok caption, Instagram post,
    /// YouTube link, blog article, or freeform notes). Returns true on success.
    @discardableResult
    func importAIItinerary(inputText: String, pdfs: [ImportPDF] = []) async -> Bool {
        guard let userId = currentUserId else {
            aiError = "Sign in required."
            return false
        }

        // A PDF is a source in its own right, so text becomes optional once
        // one is attached.
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 || !pdfs.isEmpty else {
            aiError = "Paste at least a short description, a caption, or a link, or attach a PDF."
            return false
        }

        lastAIMode = .importing
        isGeneratingAI = true
        aiError = nil
        AIRunCoordinator.shared.start(
            tripId: trip.id,
            tripTitle: trip.title,
            mode: .importing
        )

        do {
            _ = try await AIItineraryService.importItinerary(
                tripId: trip.id,
                userId: userId,
                inputText: trimmed,
                pdfs: pdfs,
                startDate: trip.startDate,
                endDate: trip.endDate
            )
            await loadItinerary()
            HapticFeedback.success()
            isGeneratingAI = false
            AIRunCoordinator.shared.finishSuccess()
            return true
        } catch {
            aiError = error.localizedDescription
            HapticFeedback.error()
            isGeneratingAI = false
            AIRunCoordinator.shared.finishError(error.localizedDescription)
            return false
        }
    }

    // MARK: - Place Search

    func searchPlaces() async {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            searchResults = []
            return
        }

        isSearching = true
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query

        // Bias search toward trip destination if available
        if let tripCoord = tripCoordinate {
            request.region = MKCoordinateRegion(
                center: tripCoord,
                latitudinalMeters: 50_000,
                longitudinalMeters: 50_000
            )
        }

        do {
            let search = MKLocalSearch(request: request)
            let response = try await search.start()
            searchResults = response.mapItems
        } catch {
            searchResults = []
        }
        isSearching = false
    }

    func selectPlace(_ mapItem: MKMapItem) {
        activityLocationName = mapItem.name ?? ""
        activityLatitude = mapItem.placemark.coordinate.latitude
        activityLongitude = mapItem.placemark.coordinate.longitude
        searchQuery = ""
        searchResults = []
    }

    func clearSelectedPlace() {
        activityLocationName = ""
        activityLatitude = nil
        activityLongitude = nil
    }

    // MARK: - Private Helpers

    private func updateActivityInDay(_ dayId: UUID, activity: Activity) {
        guard let dayIndex = days.firstIndex(where: { $0.id == dayId }),
              let actIndex = days[dayIndex].activities?.firstIndex(where: { $0.id == activity.id }) else { return }
        days[dayIndex].activities?[actIndex] = activity
    }

    private func appendActivityToDay(_ dayId: UUID, activity: Activity) {
        guard let dayIndex = days.firstIndex(where: { $0.id == dayId }) else { return }
        if days[dayIndex].activities == nil {
            days[dayIndex].activities = []
        }
        days[dayIndex].activities?.append(activity)
    }

    private func parseTimeString(_ timeString: String) -> Date? {
        let parts = timeString.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components)
    }

    /// Approximate coordinate for trip destination (for search region bias)
    private var tripCoordinate: CLLocationCoordinate2D? {
        // Use the first activity's coordinates as a proxy for destination
        allActivitiesWithCoordinates.first.map {
            CLLocationCoordinate2D(latitude: $0.activity.latitude!, longitude: $0.activity.longitude!)
        }
    }
}
