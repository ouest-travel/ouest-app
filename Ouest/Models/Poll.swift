import CoreLocation
import Foundation
import MapKit

// MARK: - Poll Status

enum PollStatus: String, Codable, CaseIterable, Sendable {
    case open
    case closed

    var label: String {
        switch self {
        case .open: "Open"
        case .closed: "Closed"
        }
    }

    var icon: String {
        switch self {
        case .open: "chart.bar.fill"
        case .closed: "checkmark.seal.fill"
        }
    }
}

// MARK: - Poll Kind

/// What the group is choosing between. The kind shapes the form and the
/// card; the voting rules are the same for all three.
enum PollKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case text
    case yesNo = "yes_no"
    case place

    var id: String { rawValue }

    var label: String {
        switch self {
        case .text: "Options"
        case .yesNo: "Yes or no"
        case .place: "Places"
        }
    }

    var icon: String {
        switch self {
        case .text: "list.bullet"
        case .yesNo: "hand.thumbsup"
        case .place: "mappin.and.ellipse"
        }
    }
}

// MARK: - Poll

struct Poll: Codable, Identifiable, Sendable {
    let id: UUID
    let tripId: UUID
    var title: String
    var description: String?
    var status: PollStatus
    var allowMultiple: Bool
    let createdBy: UUID
    let createdAt: Date?
    var updatedAt: Date?
    var closedAt: Date?
    /// When voting stops on its own. Nil means the poll stays open until
    /// someone closes it.
    var closesAt: Date?
    var kind: PollKind
    /// The option an organiser chose to settle a tie. Nil for a clear winner,
    /// which needs no choosing.
    var pickedOptionId: UUID?
    /// The itinerary activity the pick became. Cleared by the database if
    /// that activity is deleted, which puts the pick back on offer.
    var addedActivityId: UUID?
    var pickDismissedAt: Date?

    /// Nested from Supabase join
    var options: [PollOption]?
    var profile: Profile?

    enum CodingKeys: String, CodingKey {
        case id, title, description, status, options, profile, kind
        case pickedOptionId = "picked_option_id"
        case addedActivityId = "added_activity_id"
        case pickDismissedAt = "pick_dismissed_at"
        case tripId = "trip_id"
        case allowMultiple = "allow_multiple"
        case createdBy = "created_by"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case closedAt = "closed_at"
        case closesAt = "closes_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        tripId = try container.decode(UUID.self, forKey: .tripId)
        title = try container.decode(String.self, forKey: .title)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        status = try container.decodeIfPresent(PollStatus.self, forKey: .status) ?? .open
        allowMultiple = try container.decodeIfPresent(Bool.self, forKey: .allowMultiple) ?? false
        createdBy = try container.decode(UUID.self, forKey: .createdBy)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        closedAt = try container.decodeIfPresent(Date.self, forKey: .closedAt)
        closesAt = try container.decodeIfPresent(Date.self, forKey: .closesAt)
        // A kind this build does not know still has options to vote on, so
        // it is shown as a plain poll instead of failing the whole list.
        kind = (try? container.decodeIfPresent(PollKind.self, forKey: .kind)) ?? .text
        pickedOptionId = try container.decodeIfPresent(UUID.self, forKey: .pickedOptionId)
        addedActivityId = try container.decodeIfPresent(UUID.self, forKey: .addedActivityId)
        pickDismissedAt = try container.decodeIfPresent(Date.self, forKey: .pickDismissedAt)
        options = try? container.decodeIfPresent([PollOption].self, forKey: .options)
        profile = try? container.decodeIfPresent(Profile.self, forKey: .profile)
    }

    init(
        id: UUID = UUID(),
        tripId: UUID,
        title: String,
        description: String? = nil,
        status: PollStatus = .open,
        allowMultiple: Bool = false,
        createdBy: UUID,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        closedAt: Date? = nil,
        closesAt: Date? = nil,
        kind: PollKind = .text,
        pickedOptionId: UUID? = nil,
        addedActivityId: UUID? = nil,
        pickDismissedAt: Date? = nil,
        options: [PollOption]? = nil,
        profile: Profile? = nil
    ) {
        self.id = id
        self.tripId = tripId
        self.title = title
        self.description = description
        self.status = status
        self.allowMultiple = allowMultiple
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.closedAt = closedAt
        self.closesAt = closesAt
        self.kind = kind
        self.pickedOptionId = pickedOptionId
        self.addedActivityId = addedActivityId
        self.pickDismissedAt = pickDismissedAt
        self.options = options
        self.profile = profile
    }

    // MARK: - Computed

    var isOpen: Bool { isOpen(at: Date()) }

    /// A poll past its deadline is closed even while the stored status still
    /// says open. The database flips the status on a schedule, and voting
    /// has to stop on time whether or not that has happened yet.
    func isOpen(at now: Date) -> Bool {
        guard status == .open else { return false }
        guard let closesAt else { return true }
        return closesAt > now
    }

    var sortedOptions: [PollOption] {
        (options ?? []).sorted { $0.sortOrder < $1.sortOrder }
    }

    var totalVotes: Int {
        options?.reduce(0) { $0 + $1.voteCount } ?? 0
    }

    /// Everyone who has voted, counted once however many options they chose.
    var voterIds: Set<UUID> {
        Set((options ?? []).flatMap { ($0.votes ?? []).map(\.userId) })
    }

    /// What the group decided. A tie is its own answer rather than a winner
    /// picked by option order: someone in the group has to break it.
    var outcome: PollOutcome {
        let options = sortedOptions
        guard let top = options.map(\.voteCount).max(), top > 0 else { return .noVotes }
        let leaders = options.filter { $0.voteCount == top }
        return leaders.count == 1 ? .winner(leaders[0]) : .tie(leaders)
    }

    /// Where the group's pick stands once voting is over. The database
    /// applies the same rule in `poll_pick`, so the two must stay in step.
    var pickState: PollPickState {
        let pick: PollOption
        switch outcome {
        case .noVotes:
            return .none
        case .winner(let option):
            pick = option
        case .tie(let leaders):
            // A choice only counts while it is one of the tied options.
            guard let chosen = leaders.first(where: { $0.id == pickedOptionId }) else {
                return .needsTieBreak(leaders)
            }
            pick = chosen
        }
        if addedActivityId != nil { return .added(pick) }
        if pickDismissedAt != nil { return .dismissed(pick) }
        return .ready(pick)
    }

    /// Whether a pick gives the itinerary something to hold. In a yes or no
    /// poll the options are the words Yes and No, so only an answer that
    /// carries a place can be added. The database refuses the rest.
    func canAddToItinerary(_ option: PollOption) -> Bool {
        kind != .yesNo || option.hasPlace
    }

    /// What the pick is called once it is in the itinerary. A yes or no
    /// answer goes in under its place's name, not the word "Yes". The
    /// database names the activity by the same rule.
    func activityTitle(for option: PollOption) -> String {
        guard kind == .yesNo, let place = option.locationName, !place.isEmpty else { return option.title }
        return place
    }

    /// The place a yes or no poll is asking about, if it has one.
    var subjectPlace: PollOption? {
        guard kind == .yesNo else { return nil }
        return sortedOptions.first(where: \.hasPlace)
    }

    /// Short countdown for the card, such as "2h left". Rounded to the nearest
    /// unit so a three-day poll reads "3d left" the moment it is created, not
    /// "2d". Nil when there is no deadline or it has passed.
    func timeLeftText(at now: Date) -> String? {
        guard let closesAt else { return nil }
        let seconds = closesAt.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        let minutes = (seconds / 60).rounded()
        let hours = (seconds / 3_600).rounded()
        let days = (seconds / 86_400).rounded()
        if seconds < 60 { return "<1m left" }
        if minutes < 60 { return "\(Int(minutes))m left" }
        if hours < 24 { return "\(Int(hours))h left" }
        return "\(Int(days))d left"
    }

    /// The poll as it will look once this tap is saved, so the card can
    /// answer at once instead of waiting on the network. Tapping an option
    /// you already chose takes the vote back. In a single-choice poll a new
    /// choice replaces the old one.
    func togglingVote(by userId: UUID, profile: Profile?, on optionId: UUID) -> Poll {
        var copy = self
        let hadVote = options?.first { $0.id == optionId }?.hasVote(by: userId) ?? false
        copy.options = options?.map { option in
            var option = option
            if option.id == optionId || !allowMultiple {
                option.votes?.removeAll { $0.userId == userId }
            }
            if option.id == optionId && !hadVote {
                let vote = PollVote(pollId: id, optionId: optionId, userId: userId, profile: profile)
                option.votes = (option.votes ?? []) + [vote]
            }
            return option
        }
        return copy
    }
}

// MARK: - Poll Outcome

enum PollOutcome: Sendable {
    case winner(PollOption)
    case tie([PollOption])
    case noVotes
}

// MARK: - Poll Pick State

/// What is left to do with a decided poll.
enum PollPickState: Sendable {
    /// Nobody voted, so there is nothing to act on.
    case none
    /// The top options are level. An owner or editor has to choose.
    case needsTieBreak([PollOption])
    /// There is a pick, waiting to be added to the itinerary or dismissed.
    case ready(PollOption)
    case added(PollOption)
    case dismissed(PollOption)
}

// MARK: - Poll Place

/// A place chosen in the new poll form, before the poll is saved.
struct PollPlace: Identifiable, Equatable, Sendable {
    let id = UUID()
    let name: String
    /// Shown in the form so two branches of the same name can be told
    /// apart. Not saved.
    let address: String?
    let latitude: Double
    let longitude: Double
    let category: ActivityCategory

    /// Same name at the same spot, whichever search result it came from.
    func isSamePlace(as other: PollPlace) -> Bool {
        name.caseInsensitiveCompare(other.name) == .orderedSame
            && abs(latitude - other.latitude) < 0.0005
            && abs(longitude - other.longitude) < 0.0005
    }
}

// MARK: - Place Suggestions

/// What "Suggest for us" looks for. One kind per run, so a poll never asks
/// the group to choose between dinner and a museum.
enum PlaceSuggestionKind: String, CaseIterable, Identifiable, Sendable {
    case food
    case activity
    case accommodation

    var id: String { rawValue }

    var label: String {
        switch self {
        case .food: "Food"
        case .activity: "Things to do"
        case .accommodation: "Stay"
        }
    }

    var category: ActivityCategory {
        switch self {
        case .food: .food
        case .activity: .activity
        case .accommodation: .accommodation
        }
    }

    /// Whether a place of this Apple Maps type answers the question. A
    /// place the map has no type for is kept, because whoever suggested it
    /// was asked for this kind. Bars count as food and drink, which the
    /// itinerary's own categories would file under things to do.
    func accepts(_ placeType: MKPointOfInterestCategory?) -> Bool {
        guard let placeType else { return true }
        if self == .food, placeType == .nightlife { return true }
        return ActivityCategory.from(pointOfInterest: placeType) == category
    }
}

/// The travel interests of everyone on the trip, counted. Suggestions lean
/// towards what most of the group shares, not what one person likes.
struct GroupInterests: Equatable, Sendable {
    /// How many members named each interest. Interests nobody named are absent.
    let counts: [TravelInterest: Int]
    let memberCount: Int

    /// One list of raw interest values per member. Values the app does not
    /// know are ignored, and a member who lists one twice counts once.
    init(memberInterests: [[String]]) {
        var counts: [TravelInterest: Int] = [:]
        for interests in memberInterests {
            for interest in Set(interests.compactMap { TravelInterest(rawValue: $0.lowercased()) }) {
                counts[interest, default: 0] += 1
            }
        }
        self.counts = counts
        self.memberCount = memberInterests.count
    }

    /// The share of the group that named this interest, from 0 to 1.
    func share(of interest: TravelInterest) -> Double {
        guard memberCount > 0 else { return 0 }
        return Double(counts[interest] ?? 0) / Double(memberCount)
    }

    /// Most shared first. Level interests keep the order the app lists them in.
    var ranked: [TravelInterest] {
        TravelInterest.allCases
            .filter { counts[$0] != nil }
            .sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }
    }
}

extension TravelInterest {
    /// The kinds of place on Apple Maps this interest is about. Budget and
    /// luxury say how a group spends, not where it goes, so they match
    /// nothing, and photography has no place type of its own.
    var placeTypes: Set<MKPointOfInterestCategory> {
        switch self {
        case .beach: [.beach, .marina]
        case .culture: [.museum, .theater, .library]
        case .food: [.restaurant, .cafe, .bakery, .foodMarket]
        case .adventure: [.amusementPark, .campground, .nationalPark]
        case .nature: [.park, .nationalPark, .zoo, .aquarium, .beach]
        case .nightlife: [.nightlife, .brewery, .winery]
        case .history: [.museum]
        case .photography, .budget, .luxury: []
        }
    }
}

/// Rules for deciding that two descriptions are the same place.
enum PlaceMatch {
    /// Suggested coordinates are approximate, so a match may sit this far away.
    static let maxDistance: CLLocationDistance = 1_000

    /// Lowercased, without accents or punctuation, split into words.
    static func words(_ name: String) -> [String] {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// True when one name holds the other as whole words in order, so
    /// "Afternoon coffee at Café Charlot" names "Café Charlot". Very short
    /// names are refused: "Le" appears in half the titles in Paris.
    static func namesAgree(_ first: String, _ second: String) -> Bool {
        let a = words(first), b = words(second)
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        guard short.joined().count >= 4, !long.isEmpty else { return false }
        return long.indices.contains { start in
            long[start...].prefix(short.count).elementsEqual(short)
        }
    }

    /// How close two differently worded names have to sit before they count
    /// as one place. Much tighter than `maxDistance`, because the wording
    /// proves less.
    static let sameSpotDistance: CLLocationDistance = 200

    /// Words that say what kind of place something is, not which one. The
    /// map translates them, so "Musée Rodin" comes back as "Rodin Museum" on
    /// an English phone, and two names cannot be asked to share them.
    private static let kindWords: Set<String> = [
        "museum", "musee", "museo", "national", "nacional", "nazionale",
        "hotel", "hostel", "cafe", "caffe", "restaurant", "restaurante", "ristorante", "bistro", "brasserie",
        "park", "parc", "parque", "parco", "garden", "gardens", "jardin", "jardins", "giardino",
        "church", "eglise", "iglesia", "chiesa", "cathedral", "cathedrale", "catedral", "basilica", "basilique",
        "market", "marche", "mercado", "mercato", "palace", "palais", "palacio", "palazzo",
        "saint", "sainte", "santa", "santo", "place", "plaza", "piazza", "square",
        "tower", "tour", "torre", "bridge", "pont", "ponte", "puente", "street", "calle",
    ]

    /// The words that say which place a name is about: "rodin" in both
    /// "Musée Rodin" and "Rodin Museum". Short words are left out, since
    /// they are mostly "de", "the" and "at".
    static func subject(of name: String) -> Set<String> {
        Set(words(name).filter { $0.count >= 4 && !kindWords.contains($0) })
    }

    /// True when two names are about the same thing in different words or
    /// another language: one name's subject holds all of the other's. Looser
    /// than `namesAgree`, so it only counts between places at the same spot.
    static func namesShareSubject(_ first: String, _ second: String) -> Bool {
        let a = subject(of: first), b = subject(of: second)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a.isSubset(of: b) || b.isSubset(of: a)
    }

    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    /// True when the group already has this place, in the poll or in the
    /// itinerary. Planned stops are often titled "Dinner at Breizh Café" and
    /// an imported itinerary places them only roughly, so agreeing names
    /// count across `maxDistance`. A stop worded differently ("The Louvre"
    /// for "Musée du Louvre") counts when it is the same kind of place at
    /// the same spot, which keeps the hotel beside the Louvre on offer.
    static func isAlreadyKnown(_ place: PollPlace, as known: PollPlace) -> Bool {
        let apart = distance(
            CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
            CLLocationCoordinate2D(latitude: known.latitude, longitude: known.longitude)
        )
        if namesAgree(place.name, known.name) { return apart <= maxDistance }
        return place.category == known.category
            && apart <= sameSpotDistance
            && namesShareSubject(place.name, known.name)
    }

    /// A suggestion counts as real only when the map has a place of that
    /// name near where the suggestion said it was. The map may word the name
    /// its own way, so right at the stated spot a shared subject is enough.
    static func confirms(
        _ candidate: PlaceCandidate, mapName: String, mapCoordinate: CLLocationCoordinate2D
    ) -> Bool {
        let apart = distance(candidate.coordinate, mapCoordinate)
        if namesAgree(candidate.name, mapName) { return apart <= maxDistance }
        return apart <= sameSpotDistance && namesShareSubject(candidate.name, mapName)
    }
}

/// A place somebody suggested, before Apple Maps has confirmed it exists.
/// Shared itineraries and AI both produce names and rough coordinates that
/// may be wrong, so neither goes into a poll unchecked.
struct PlaceCandidate: Equatable, Sendable {
    let name: String
    let latitude: Double
    let longitude: Double
    /// The shared trips that include it. Empty when AI suggested it.
    let tripIds: Set<UUID>

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Turns stops from shared trips into candidates, the ones in most trips
    /// first. A place listed by several trips becomes one candidate, and
    /// stops by people the user has blocked are left out. `limit` keeps the
    /// number of map lookups small.
    static func fromSharedTrips(
        _ stops: [SharedTripStop], blocked: Set<UUID> = [], limit: Int
    ) -> [PlaceCandidate] {
        var candidates: [PlaceCandidate] = []
        for stop in stops where !blocked.contains(stop.createdBy) {
            let incoming = PlaceCandidate(
                name: stop.title, latitude: stop.latitude, longitude: stop.longitude, tripIds: [stop.tripId]
            )
            if let index = candidates.firstIndex(where: {
                PlaceMatch.words($0.name) == PlaceMatch.words(incoming.name)
                    && PlaceMatch.distance($0.coordinate, incoming.coordinate) <= PlaceMatch.maxDistance
            }) {
                let existing = candidates[index]
                candidates[index] = PlaceCandidate(
                    name: existing.name, latitude: existing.latitude, longitude: existing.longitude,
                    tripIds: existing.tripIds.union(incoming.tripIds)
                )
            } else {
                candidates.append(incoming)
            }
        }
        // sorted(by:) is not stable, so level candidates are ordered by where
        // they first appeared.
        return candidates.enumerated()
            .sorted { ($0.element.tripIds.count, $1.offset) > ($1.element.tripIds.count, $0.offset) }
            .prefix(limit)
            .map(\.element)
    }
}

/// A stop in someone's public itinerary, as read for suggestions.
struct SharedTripStop: Decodable, Equatable, Sendable {
    let title: String
    let latitude: Double
    let longitude: Double
    let tripId: UUID
    let createdBy: UUID

    init(title: String, latitude: Double, longitude: Double, tripId: UUID, createdBy: UUID) {
        self.title = title
        self.latitude = latitude
        self.longitude = longitude
        self.tripId = tripId
        self.createdBy = createdBy
    }

    private enum CodingKeys: String, CodingKey { case title, latitude, longitude, day }
    private enum DayKeys: String, CodingKey { case trip }
    private enum TripKeys: String, CodingKey {
        case id
        case createdBy = "created_by"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        latitude = try container.decode(Double.self, forKey: .latitude)
        longitude = try container.decode(Double.self, forKey: .longitude)
        let trip = try container
            .nestedContainer(keyedBy: DayKeys.self, forKey: .day)
            .nestedContainer(keyedBy: TripKeys.self, forKey: .trip)
        tripId = try trip.decode(UUID.self, forKey: .id)
        createdBy = try trip.decode(UUID.self, forKey: .createdBy)
    }
}

/// A suggestion Apple Maps has confirmed, ready to offer in a poll.
struct PlaceSuggestion: Identifiable, Equatable, Sendable {
    /// How many confirmed places are enough that AI is not asked for more.
    static let enough = 4

    let place: PollPlace
    /// The shared trips that include it. Empty when AI suggested it.
    let tripIds: Set<UUID>
    /// What Apple Maps says the place is, used to match it to interests.
    let placeType: MKPointOfInterestCategory?

    var id: UUID { place.id }
    var isFromSharedTrips: Bool { !tripIds.isEmpty }

    /// The group's interests this place is about, most shared first.
    func matchedInterests(for group: GroupInterests) -> [TravelInterest] {
        guard let placeType else { return [] }
        return group.ranked.filter { $0.placeTypes.contains(placeType) }
    }

    /// How well the place fits the group: the share of members behind each
    /// interest it matches, added up.
    func fit(for group: GroupInterests) -> Double {
        matchedInterests(for: group).reduce(0) { $0 + group.share(of: $1) }
    }

    /// Why the place is on the list, in a line.
    func reason(for group: GroupInterests) -> String {
        let source: String = switch tripIds.count {
        case 0: "Suggested by AI"
        case 1: "In a shared trip"
        default: "In \(tripIds.count) shared trips"
        }
        guard let interest = matchedInterests(for: group).first else { return source }
        return "\(source) · \(interest.label)"
    }

    /// The list to show: one row per real place, nothing the group already
    /// has, shared trips ahead of AI, then the best fit for the group, then
    /// the places in most trips.
    static func ranked(
        _ suggestions: [PlaceSuggestion], for group: GroupInterests, excluding known: [PollPlace]
    ) -> [PlaceSuggestion] {
        var merged: [PlaceSuggestion] = []
        for suggestion in suggestions where !known.contains(where: { PlaceMatch.isAlreadyKnown(suggestion.place, as: $0) }) {
            if let index = merged.firstIndex(where: { $0.place.isSamePlace(as: suggestion.place) }) {
                let existing = merged[index]
                merged[index] = PlaceSuggestion(
                    place: existing.place,
                    tripIds: existing.tripIds.union(suggestion.tripIds),
                    placeType: existing.placeType
                )
            } else {
                merged.append(suggestion)
            }
        }

        func key(_ suggestion: PlaceSuggestion) -> (Int, Double, Int) {
            (suggestion.isFromSharedTrips ? 1 : 0, suggestion.fit(for: group), suggestion.tripIds.count)
        }
        return merged.enumerated()
            .sorted { lhs, rhs in
                let a = key(lhs.element), b = key(rhs.element)
                return a != b ? a > b : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

extension PollPlace {
    /// A stop already planned on this trip, as a place to leave out of
    /// suggestions. Nil when the stop is not on the map.
    init?(planned activity: Activity) {
        guard let latitude = activity.latitude, let longitude = activity.longitude else { return nil }
        self.init(
            name: activity.title, address: activity.locationName,
            latitude: latitude, longitude: longitude, category: activity.category
        )
    }
}

// MARK: - Poll Deadline

/// How long a new poll stays open. The short choices are there because many
/// group decisions are about today: where to eat tonight cannot wait three days.
enum PollDeadline: String, CaseIterable, Identifiable, Sendable {
    case none
    case oneHour
    case threeHours
    case oneDay
    case threeDays

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: "No deadline"
        case .oneHour: "In 1 hour"
        case .threeHours: "In 3 hours"
        case .oneDay: "In 24 hours"
        case .threeDays: "In 3 days"
        }
    }

    private var duration: TimeInterval? {
        switch self {
        case .none: nil
        case .oneHour: 3_600
        case .threeHours: 3 * 3_600
        case .oneDay: 86_400
        case .threeDays: 3 * 86_400
        }
    }

    func closesAt(from now: Date) -> Date? {
        duration.map { now.addingTimeInterval($0) }
    }

    /// Three days while the group is planning, three hours once the trip is
    /// under way and the choices are about today.
    static func suggested(for trip: Trip, now: Date) -> PollDeadline {
        guard let start = trip.startDate, let end = trip.endDate else { return .threeDays }
        // The end date is the start of the trip's last day, which still counts.
        let underWay = now >= start && now < end.addingTimeInterval(86_400)
        return underWay ? .threeHours : .threeDays
    }
}

// MARK: - Poll Option

struct PollOption: Codable, Identifiable, Sendable {
    let id: UUID
    let pollId: UUID
    var title: String
    var sortOrder: Int
    let createdAt: Date?
    /// The real place behind this option, when it has one. The winner can
    /// then go into the itinerary without anyone typing it again.
    var locationName: String?
    var latitude: Double?
    var longitude: Double?
    var category: ActivityCategory?

    /// Nested from Supabase join
    var votes: [PollVote]?

    enum CodingKeys: String, CodingKey {
        case id, title, votes, latitude, longitude, category
        case pollId = "poll_id"
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case locationName = "location_name"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        pollId = try container.decode(UUID.self, forKey: .pollId)
        title = try container.decode(String.self, forKey: .title)
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        locationName = try container.decodeIfPresent(String.self, forKey: .locationName)
        latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        category = (try? container.decodeIfPresent(ActivityCategory.self, forKey: .category)) ?? nil
        votes = try? container.decodeIfPresent([PollVote].self, forKey: .votes)
    }

    init(
        id: UUID = UUID(),
        pollId: UUID,
        title: String,
        sortOrder: Int = 0,
        createdAt: Date? = nil,
        locationName: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        category: ActivityCategory? = nil,
        votes: [PollVote]? = nil
    ) {
        self.id = id
        self.pollId = pollId
        self.title = title
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.locationName = locationName
        self.latitude = latitude
        self.longitude = longitude
        self.category = category
        self.votes = votes
    }

    // MARK: - Computed

    var voteCount: Int { votes?.count ?? 0 }

    /// True when the option can be put on a map.
    var hasPlace: Bool { latitude != nil && longitude != nil }

    func votePercentage(totalVotes: Int) -> Double {
        guard totalVotes > 0 else { return 0 }
        return Double(voteCount) / Double(totalVotes)
    }

    func hasVote(by userId: UUID) -> Bool {
        votes?.contains(where: { $0.userId == userId }) ?? false
    }
}

extension PollOption {
    /// The day whose stops are nearest this place, so the pick lands where
    /// the group will already be. Nil when the option has no place, or no
    /// day has a stop on the map yet. Level days go to the earlier one.
    func nearestDay(in days: [ItineraryDay]) -> ItineraryDay? {
        guard let latitude, let longitude else { return nil }
        let here = CLLocation(latitude: latitude, longitude: longitude)

        func distance(to day: ItineraryDay) -> CLLocationDistance? {
            (day.activities ?? []).compactMap { activity -> CLLocationDistance? in
                guard let lat = activity.latitude, let lng = activity.longitude else { return nil }
                return here.distance(from: CLLocation(latitude: lat, longitude: lng))
            }.min()
        }

        return days
            .sorted { $0.dayNumber < $1.dayNumber }
            .compactMap { day in distance(to: day).map { (day: day, distance: $0) } }
            // Whole metres: the same two points can measure a hair apart from
            // one call to the next, which would break a tie at random.
            .min { $0.distance.rounded() < $1.distance.rounded() }?
            .day
    }
}

// MARK: - Poll Vote

struct PollVote: Codable, Identifiable, Sendable {
    let id: UUID
    let pollId: UUID
    let optionId: UUID
    let userId: UUID
    let createdAt: Date?

    /// Nested from Supabase join
    var profile: Profile?

    enum CodingKeys: String, CodingKey {
        case id, profile
        case pollId = "poll_id"
        case optionId = "option_id"
        case userId = "user_id"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        pollId = try container.decode(UUID.self, forKey: .pollId)
        optionId = try container.decode(UUID.self, forKey: .optionId)
        userId = try container.decode(UUID.self, forKey: .userId)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        profile = try? container.decodeIfPresent(Profile.self, forKey: .profile)
    }

    init(
        id: UUID = UUID(),
        pollId: UUID,
        optionId: UUID,
        userId: UUID,
        createdAt: Date? = nil,
        profile: Profile? = nil
    ) {
        self.id = id
        self.pollId = pollId
        self.optionId = optionId
        self.userId = userId
        self.createdAt = createdAt
        self.profile = profile
    }
}

// MARK: - Payloads

struct CreatePollPayload: Codable, Sendable {
    let tripId: UUID
    let title: String
    let description: String?
    let allowMultiple: Bool
    let createdBy: UUID
    /// Left out of the request when nil, so a poll without a deadline is
    /// stored with none.
    var closesAt: Date? = nil
    /// Left out of the request when nil, and the database then stores a
    /// plain text poll.
    var kind: PollKind? = nil

    enum CodingKeys: String, CodingKey {
        case title, description, kind
        case tripId = "trip_id"
        case allowMultiple = "allow_multiple"
        case createdBy = "created_by"
        case closesAt = "closes_at"
    }
}

struct CreatePollOptionPayload: Codable, Sendable {
    let pollId: UUID
    let title: String
    let sortOrder: Int
    var locationName: String? = nil
    var latitude: Double? = nil
    var longitude: Double? = nil
    var category: ActivityCategory? = nil
    /// Set on every option of a poll where any option has a place. Not sent.
    var writesPlaceFields = false

    enum CodingKeys: String, CodingKey {
        case title, latitude, longitude, category
        case pollId = "poll_id"
        case sortOrder = "sort_order"
        case locationName = "location_name"
    }

    /// Options are inserted as one batch, and the API rejects a batch whose
    /// rows have different keys. A yes or no poll can have a place on "Yes"
    /// and none on "No", so in a poll with places an empty place field is
    /// written as null instead of being left out. A poll with no places
    /// sends none of them.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(pollId, forKey: .pollId)
        try container.encode(title, forKey: .title)
        try container.encode(sortOrder, forKey: .sortOrder)
        guard writesPlaceFields else { return }
        try container.encode(locationName, forKey: .locationName)
        try container.encode(latitude, forKey: .latitude)
        try container.encode(longitude, forKey: .longitude)
        try container.encode(category, forKey: .category)
    }

    /// The options a new poll is saved with, by kind.
    ///
    /// - text: the typed options, blanks dropped.
    /// - yes or no: always "Yes" then "No". A place, if given, rides on "Yes".
    /// - place: one option per place, named after it. The place's name is
    ///   also its `location_name`, as the itinerary stores places.
    static func options(
        for kind: PollKind,
        pollId: UUID,
        texts: [String],
        places: [PollPlace],
        yesNoPlace: PollPlace?
    ) -> [CreatePollOptionPayload] {
        func placed(_ title: String, _ order: Int, _ place: PollPlace?) -> CreatePollOptionPayload {
            CreatePollOptionPayload(
                pollId: pollId, title: title, sortOrder: order,
                locationName: place?.name, latitude: place?.latitude,
                longitude: place?.longitude, category: place?.category
            )
        }

        var options: [CreatePollOptionPayload]
        switch kind {
        case .text:
            options = texts
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .enumerated()
                .map { placed($1, $0, nil) }
        case .yesNo:
            options = [placed("Yes", 0, yesNoPlace), placed("No", 1, nil)]
        case .place:
            options = places.enumerated().map { placed($1.name, $0, $1) }
        }

        let anyPlace = options.contains { $0.latitude != nil }
        for index in options.indices { options[index].writesPlaceFields = anyPlace }
        return options
    }
}

struct CreatePollVotePayload: Codable, Sendable {
    let pollId: UUID
    let optionId: UUID
    let userId: UUID

    enum CodingKeys: String, CodingKey {
        case pollId = "poll_id"
        case optionId = "option_id"
        case userId = "user_id"
    }
}

struct ClosePollPayload: Codable, Sendable {
    let status: PollStatus
    let closedAt: Date

    enum CodingKeys: String, CodingKey {
        case status
        case closedAt = "closed_at"
    }
}
