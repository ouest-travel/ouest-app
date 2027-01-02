import Foundation
import MapKit

@MainActor @Observable
final class PollsViewModel {

    // MARK: - List State

    var polls: [Poll] = []
    var isLoading = false

    var failure: OuestError?

    var failureDetail: String?

    /// Trip members, for showing how many have voted and who has not.
    var members: [TripMember] = []

    /// Outcome of an action on a poll that is already on screen.
    var toast: OuestToast?

    // MARK: - Group Pick State

    /// The trip's days, loaded when someone goes to add a pick to one.
    var days: [ItineraryDay] = []
    var isLoadingDays = false
    var daysFailed = false
    /// The poll whose pick is being settled, added or dismissed.
    var resolvingPollId: UUID?

    // MARK: - Form State

    var pollTitle = ""
    var pollDescription = ""
    var allowMultiple = false
    var optionTexts: [String] = ["", ""]
    var kind: PollKind = .text
    /// The places a place poll chooses between.
    var places: [PollPlace] = []
    /// The place a yes or no poll is asking about. Optional.
    var yesNoPlace: PollPlace?
    var deadline: PollDeadline
    var isSaving = false
    /// Shown in the form when a poll could not be created.
    var formError: String?

    // MARK: - Place Search State

    var placeQuery = ""
    var placeResults: [MKMapItem] = []
    var isSearchingPlaces = false
    /// Where the trip is, so a search for "pizza" finds pizza there and not
    /// near the phone. Looked up once.
    private var destinationRegion: MKCoordinateRegion?

    // MARK: - Suggestion State

    var suggestionKind: PlaceSuggestionKind = .food
    /// Confirmed places to offer, best first.
    var suggestions: [PlaceSuggestion] = []
    var selectedSuggestionIds: Set<UUID> = []
    var isLoadingSuggestions = false
    var isAskingAI = false
    /// Set when the trip's destination could not be found on the map, so
    /// there is nowhere to look for places.
    var suggestionsUnavailable = false
    /// Set when asking AI failed. Places from shared trips stay on screen.
    var aiSuggestionsFailed = false
    /// AI is asked once per run. A second ask would mostly repeat the first.
    private(set) var hasAskedAI = false
    /// Tells a finished lookup whether the member has since asked for
    /// something else, so an old answer never replaces a newer one.
    private var suggestionRun = 0

    /// How many places a run puts forward.
    static let suggestionLimit = 8

    /// What the group's members said they like, counted.
    var groupInterests: GroupInterests {
        GroupInterests(memberInterests: members.map { $0.profile?.travelInterests ?? [] })
    }

    /// True when shared trips fell short and AI has not been asked yet.
    var canAskAI: Bool {
        !isLoadingSuggestions && !isAskingAI && !hasAskedAI && !suggestionsUnavailable
            && suggestions.count < PlaceSuggestion.enough
    }

    /// How many of the selected suggestions still fit in the poll.
    var suggestionRoom: Int { max(0, 10 - places.count) }

    // MARK: - Internal

    let trip: Trip
    private(set) var currentUserId: UUID?

    init(trip: Trip) {
        self.trip = trip
        self.deadline = PollDeadline.suggested(for: trip, now: Date())
    }

    // MARK: - Computed

    /// Every member votes, but the database lets only owners and editors
    /// start a poll.
    var canCreatePolls: Bool {
        members.first { $0.userId == currentUserId }?.role.canEdit ?? false
    }

    var isFormValid: Bool {
        let trimmedTitle = pollTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return false }
        switch kind {
        case .text:
            let validOptions = optionTexts.filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return validOptions.count >= 2
        case .yesNo:
            return true
        case .place:
            return places.count >= 2
        }
    }

    var canAddPlace: Bool { places.count < 10 }

    // MARK: - Load

    func loadPolls() async {
        isLoading = polls.isEmpty

        failure = nil

        failureDetail = nil

        do {
            currentUserId = try await SupabaseManager.client.auth.session.user.id
            polls = try await PollService.fetchPolls(tripId: trip.id)
            // Turnout is an extra. If the member list fails the cards fall
            // back to a plain vote count rather than the whole screen failing.
            if members.isEmpty, let fetched = try? await TripService.fetchMembers(tripId: trip.id) {
                members = fetched
            }
        } catch {

            failure = OuestError(error)

            failureDetail = error.localizedDescription

            // With polls already on screen the error screen would hide them.
            if !polls.isEmpty { toast = .failure("Couldn't refresh the polls") }
        }

        isLoading = false
    }

    // MARK: - Create Poll

    func createPoll() async -> Bool {
        guard let userId = currentUserId else { return false }
        isSaving = true
        formError = nil

        do {
            let payload = CreatePollPayload(
                tripId: trip.id,
                title: pollTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                description: pollDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? nil : pollDescription.trimmingCharacters(in: .whitespacesAndNewlines),
                // Yes or no has one answer per person by definition.
                allowMultiple: kind == .yesNo ? false : allowMultiple,
                createdBy: userId,
                closesAt: deadline.closesAt(from: Date()),
                kind: kind == .text ? nil : kind
            )

            let poll = try await PollService.createPoll(payload)

            // Create options
            let optionPayloads = CreatePollOptionPayload.options(
                for: kind, pollId: poll.id, texts: optionTexts,
                places: places, yesNoPlace: yesNoPlace
            )

            if !optionPayloads.isEmpty {
                try await PollService.createOptions(optionPayloads)
            }

            // Re-fetch to get full nested data
            await loadPolls()
            resetForm()
            isSaving = false
            return true
        } catch {
            formError = "Couldn't create the poll. Check your connection and try again."
            isSaving = false
            return false
        }
    }

    // MARK: - Vote

    func toggleVote(poll: Poll, option: PollOption) async {
        guard let userId = currentUserId, poll.isOpen else { return }

        let alreadyVoted = option.hasVote(by: userId)

        // Show the vote now and save it after, so the card answers the tap.
        // The reload below replaces this guess with what the server stored.
        let before = polls
        if let index = polls.firstIndex(where: { $0.id == poll.id }) {
            let profile = members.first { $0.userId == userId }?.profile
            polls[index] = poll.togglingVote(by: userId, profile: profile, on: option.id)
        }

        do {
            if alreadyVoted {
                // Unvote
                try await PollService.unvote(pollId: poll.id, optionId: option.id, userId: userId)
            } else {
                if !poll.allowMultiple {
                    // Single-choice: remove all existing votes first
                    try await PollService.removeAllVotes(pollId: poll.id, userId: userId)
                }
                // Cast vote
                let payload = CreatePollVotePayload(pollId: poll.id, optionId: option.id, userId: userId)
                try await PollService.vote(payload)
            }

            // Re-fetch to get updated vote data
            await loadPolls()
        } catch {
            polls = before
            toast = .failure("Couldn't save your vote")
            // A single-choice vote removes the old choice before adding the
            // new one, so a failure can leave the server between the two.
            await loadPolls()
        }
    }

    // MARK: - Turnout

    /// Members who have voted on this poll and members still to vote.
    /// Both are empty when the member list is not loaded.
    func turnout(for poll: Poll) -> (voted: [TripMember], waiting: [TripMember]) {
        let voterIds = poll.voterIds
        return (
            members.filter { voterIds.contains($0.userId) },
            members.filter { !voterIds.contains($0.userId) }
        )
    }

    // MARK: - Group Pick

    func loadDays() async {
        isLoadingDays = days.isEmpty
        daysFailed = false
        do {
            days = try await ItineraryService.fetchDays(tripId: trip.id)
        } catch {
            daysFailed = true
        }
        isLoadingDays = false
    }

    func breakTie(_ poll: Poll, choosing option: PollOption) async {
        await resolve(poll, failure: "Couldn't settle the tie") {
            try await PollService.breakTie(pollId: poll.id, optionId: option.id)
        }
    }

    /// Returns true when the pick is now in the itinerary.
    func addPick(of poll: Poll, to day: ItineraryDay) async -> Bool {
        let added = await resolve(poll, failure: "Couldn't add it to the itinerary") {
            try await PollService.addPickToDay(pollId: poll.id, dayId: day.id)
        }
        if added { toast = .success("Added to Day \(day.dayNumber)") }
        return added
    }

    func dismissPick(of poll: Poll) async {
        await resolve(poll, failure: "Couldn't dismiss the pick") {
            try await PollService.dismissPick(pollId: poll.id)
        }
    }

    /// Runs one pick action, then reloads so the card shows what the
    /// database decided rather than a guess.
    @discardableResult
    private func resolve(_ poll: Poll, failure: String, _ action: () async throws -> Void) async -> Bool {
        guard resolvingPollId == nil else { return false }
        resolvingPollId = poll.id
        defer { resolvingPollId = nil }
        do {
            try await action()
            await loadPolls()
            return true
        } catch {
            toast = .failure(failure)
            return false
        }
    }

    // MARK: - Close Poll

    func closePoll(_ poll: Poll) async {
        do {
            let updated = try await PollService.closePoll(id: poll.id)
            if let index = polls.firstIndex(where: { $0.id == poll.id }) {
                polls[index] = updated
            }
        } catch {
            toast = .failure("Couldn't close the poll")
        }
    }

    // MARK: - Delete Poll

    func deletePoll(_ poll: Poll) async {
        do {
            try await PollService.deletePoll(id: poll.id)
            polls.removeAll { $0.id == poll.id }
        } catch {
            toast = .failure("Couldn't delete the poll")
        }
    }

    // MARK: - Form Helpers

    func addOption() {
        guard optionTexts.count < 10 else { return }
        optionTexts.append("")
    }

    func removeOption(at index: Int) {
        guard optionTexts.count > 2 else { return }
        optionTexts.remove(at: index)
    }

    // MARK: - Place Search

    func searchPlaces() async {
        let query = placeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            placeResults = []
            return
        }

        isSearchingPlaces = true
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let region = await resolveDestinationRegion() { request.region = region }

        let results = (try? await MKLocalSearch(request: request).start())?.mapItems ?? []
        // A slower, older search must not replace the results of a newer one.
        if query == placeQuery.trimmingCharacters(in: .whitespacesAndNewlines) {
            placeResults = results
        }
        isSearchingPlaces = false
    }

    /// The area around the trip's destination, looked up once. Nil when the
    /// destination is not somewhere the map knows.
    private func resolveDestinationRegion() async -> MKCoordinateRegion? {
        if destinationRegion == nil,
           let coordinate = try? await GeocodingService.geocode(trip.destination) {
            destinationRegion = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude),
                latitudinalMeters: 50_000,
                longitudinalMeters: 50_000
            )
        }
        return destinationRegion
    }

    /// Adds the place to a place poll, or makes it the subject of a yes or
    /// no poll. Returns false when a place poll already has it.
    @discardableResult
    func choosePlace(_ item: MKMapItem) -> Bool {
        let place = Self.place(from: item)
        clearPlaceSearch()

        if kind == .yesNo {
            yesNoPlace = place
            return true
        }
        guard canAddPlace, !places.contains(where: { $0.isSamePlace(as: place) }) else { return false }
        places.append(place)
        return true
    }

    /// True when a place poll already offers this search result.
    func hasPlace(_ item: MKMapItem) -> Bool {
        guard kind == .place else { return false }
        return places.contains { $0.isSamePlace(as: Self.place(from: item)) }
    }

    private static func place(from item: MKMapItem) -> PollPlace {
        let coordinate = item.placemark.coordinate
        return PollPlace(
            name: item.name ?? "Unnamed place",
            // The street address, so two branches of one name can be told apart.
            address: item.placemark.title,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            category: ActivityCategory.from(pointOfInterest: item.pointOfInterestCategory)
        )
    }

    func removePlace(_ place: PollPlace) {
        places.removeAll { $0.id == place.id }
    }

    func clearPlaceSearch() {
        placeQuery = ""
        placeResults = []
        isSearchingPlaces = false
    }

    // MARK: - Suggest For Us

    /// Fills `suggestions` with places of the chosen kind: first from
    /// finished public trips to the same area, then, when those fall short
    /// and the member has agreed to it, from AI. Every place is confirmed
    /// against Apple Maps before it is shown.
    func loadSuggestions(aiAllowed: Bool) async {
        suggestionRun += 1
        let run = suggestionRun
        suggestions = []
        selectedSuggestionIds = []
        suggestionsUnavailable = false
        aiSuggestionsFailed = false
        hasAskedAI = false
        isAskingAI = false
        isLoadingSuggestions = true
        defer { if run == suggestionRun { isLoadingSuggestions = false } }

        guard let region = await resolveDestinationRegion() else {
            if run == suggestionRun { suggestionsUnavailable = true }
            return
        }
        // Planned stops are left out of the list. If the itinerary fails to
        // load the worst case is a suggestion the group already has.
        if days.isEmpty { await loadDays() }

        let kind = suggestionKind
        let latitudes = (region.center.latitude - region.span.latitudeDelta / 2)
            ... (region.center.latitude + region.span.latitudeDelta / 2)
        let longitudes = (region.center.longitude - region.span.longitudeDelta / 2)
            ... (region.center.longitude + region.span.longitudeDelta / 2)

        // Shared trips are a bonus. If they cannot be read, AI can still help.
        let stops = (try? await PollService.fetchSharedStops(
            category: kind.category, latitudes: latitudes, longitudes: longitudes, excludingTrip: trip.id
        )) ?? []
        var blocked: Set<UUID> = []
        if let currentUserId, let ids = try? await ModerationService.fetchBlockedIds(for: currentUserId) {
            blocked = ids
        }

        // Shuffled so that when many places are level, a second run offers
        // different ones. Places in more trips still come first.
        let candidates = PlaceCandidate.fromSharedTrips(
            stops.shuffled(), blocked: blocked, limit: Self.suggestionLimit
        )
        let confirmed = await confirm(candidates, kind: kind)
        guard run == suggestionRun else { return }
        show(confirmed)

        if aiAllowed, suggestions.count < PlaceSuggestion.enough {
            await askAI()
        }
    }

    /// Adds AI suggestions to what shared trips gave. Call only after the
    /// member has agreed to share trip details with the AI provider.
    func askAI() async {
        guard !isAskingAI, !hasAskedAI, let region = destinationRegion else { return }
        let run = suggestionRun
        isAskingAI = true
        aiSuggestionsFailed = false
        defer { if run == suggestionRun { isAskingAI = false } }

        do {
            let kind = suggestionKind
            // Only names from Apple Maps are sent. Itinerary titles are
            // written by members and can say anything.
            let candidates = try await PollService.suggestPlacesWithAI(
                tripId: trip.id, kind: kind,
                latitude: region.center.latitude, longitude: region.center.longitude,
                excluding: places.map(\.name) + suggestions.map(\.place.name)
            )
            let confirmed = await confirm(candidates, kind: kind)
            guard run == suggestionRun else { return }
            hasAskedAI = true
            show(suggestions + confirmed)
        } catch {
            guard run == suggestionRun else { return }
            aiSuggestionsFailed = true
        }
    }

    /// Ranks the confirmed places, drops what the group already has, and
    /// ticks the best few so one tap adds them.
    private func show(_ confirmed: [PlaceSuggestion]) {
        let planned = days.flatMap { $0.activities ?? [] }.compactMap { PollPlace(planned: $0) }
        let alreadyShown = Set(suggestions.map(\.id))

        suggestions = Array(
            PlaceSuggestion.ranked(confirmed, for: groupInterests, excluding: places + planned)
                .prefix(Self.suggestionLimit)
        )
        // Ticks on places already on screen stay as the member left them.
        // Only places new to the list are ticked, up to a pollful.
        var selection = selectedSuggestionIds.intersection(suggestions.map(\.id))
        let target = min(PlaceSuggestion.enough, suggestionRoom)
        for suggestion in suggestions where !alreadyShown.contains(suggestion.id) && selection.count < target {
            selection.insert(suggestion.id)
        }
        selectedSuggestionIds = selection
    }

    /// Looks each candidate up on Apple Maps and keeps the ones it finds,
    /// in the order they came. The poll then carries the map's own name,
    /// address and coordinates. The lookups run together: one after another
    /// they took about ten seconds for eight places.
    private func confirm(_ candidates: [PlaceCandidate], kind: PlaceSuggestionKind) async -> [PlaceSuggestion] {
        // One task per place, all started before any is awaited.
        let lookups = candidates.map { candidate in
            Task { @MainActor in await Self.lookUp(candidate, kind: kind) }
        }
        var confirmed: [PlaceSuggestion] = []
        for lookup in lookups {
            if let suggestion = await lookup.value { confirmed.append(suggestion) }
        }
        return confirmed
    }

    private static func lookUp(_ candidate: PlaceCandidate, kind: PlaceSuggestionKind) async -> PlaceSuggestion? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = candidate.name
        request.resultTypes = .pointOfInterest
        request.region = MKCoordinateRegion(
            center: candidate.coordinate,
            latitudinalMeters: PlaceMatch.maxDistance * 2,
            longitudinalMeters: PlaceMatch.maxDistance * 2
        )
        let items = (try? await MKLocalSearch(request: request).start())?.mapItems ?? []
        guard let item = items.first(where: {
            PlaceMatch.confirms(candidate, mapName: $0.name ?? "", mapCoordinate: $0.placemark.coordinate)
        }) else { return nil }

        // A museum found while looking for somewhere to eat is not an answer.
        guard kind.accepts(item.pointOfInterestCategory) else { return nil }
        let found = place(from: item)
        return PlaceSuggestion(
            place: PollPlace(
                name: found.name, address: found.address,
                latitude: found.latitude, longitude: found.longitude,
                category: kind.category
            ),
            tripIds: candidate.tripIds, placeType: item.pointOfInterestCategory
        )
    }

    func toggleSuggestion(_ suggestion: PlaceSuggestion) {
        if selectedSuggestionIds.contains(suggestion.id) {
            selectedSuggestionIds.remove(suggestion.id)
        } else if selectedSuggestionIds.count < suggestionRoom {
            selectedSuggestionIds.insert(suggestion.id)
        }
    }

    /// Puts the ticked suggestions into the poll. Returns how many went in.
    @discardableResult
    func addSelectedSuggestions() -> Int {
        let chosen = suggestions
            .filter { selectedSuggestionIds.contains($0.id) }
            .prefix(suggestionRoom)
            .map(\.place)
        places.append(contentsOf: chosen)
        clearSuggestions()
        return chosen.count
    }

    func clearSuggestions() {
        suggestionRun += 1
        suggestions = []
        selectedSuggestionIds = []
        isLoadingSuggestions = false
        isAskingAI = false
        suggestionsUnavailable = false
        aiSuggestionsFailed = false
        hasAskedAI = false
    }

    func resetForm() {
        pollTitle = ""
        pollDescription = ""
        allowMultiple = false
        optionTexts = ["", ""]
        kind = .text
        places = []
        yesNoPlace = nil
        clearPlaceSearch()
        clearSuggestions()
        deadline = PollDeadline.suggested(for: trip, now: Date())
        isSaving = false
        formError = nil
    }

    // MARK: - Permission Helpers

    func canClose(_ poll: Poll) -> Bool {
        guard let userId = currentUserId else { return false }
        return poll.createdBy == userId || trip.createdBy == userId
    }

    func canDelete(_ poll: Poll) -> Bool {
        canClose(poll)
    }
}
