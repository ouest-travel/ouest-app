import Foundation
import MapKit
import Testing
@testable import Ouest

@Suite("Poll Models")
struct PollModelTests {

    // MARK: - Supabase Decoder

    /// Builds the same custom decoder the app uses for Supabase dates.
    private static var supabaseDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        let dateOnly = DateFormatter()
        dateOnly.dateFormat = "yyyy-MM-dd"
        dateOnly.timeZone = TimeZone(identifier: "UTC")

        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            let isoWithFrac = ISO8601DateFormatter()
            isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let isoPlain = ISO8601DateFormatter()
            isoPlain.formatOptions = [.withInternetDateTime]
            if let d = isoWithFrac.date(from: str) { return d }
            if let d = isoPlain.date(from: str) { return d }
            if let d = dateOnly.date(from: str) { return d }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Bad date: \(str)")
        }
        return decoder
    }

    // MARK: - PollStatus

    @Test("All poll status cases have labels")
    func statusLabels() {
        for status in PollStatus.allCases {
            #expect(!status.label.isEmpty)
        }
    }

    @Test("All poll status cases have icons")
    func statusIcons() {
        for status in PollStatus.allCases {
            #expect(!status.icon.isEmpty)
        }
    }

    @Test("PollStatus label values match expected")
    func statusLabelValues() {
        #expect(PollStatus.open.label == "Open")
        #expect(PollStatus.closed.label == "Closed")
    }

    @Test("PollStatus raw values encode correctly")
    func statusRawValues() {
        #expect(PollStatus.open.rawValue == "open")
        #expect(PollStatus.closed.rawValue == "closed")
    }

    @Test("PollStatus has exactly 2 cases")
    func statusCount() {
        #expect(PollStatus.allCases.count == 2)
    }

    // MARK: - Poll Decoding

    @Test("Decodes a full poll from JSON")
    func decodeFullPoll() throws {
        let json = """
        {
            "id": "11111111-1111-1111-1111-111111111111",
            "trip_id": "22222222-2222-2222-2222-222222222222",
            "title": "Where should we eat?",
            "description": "Pick a restaurant for Friday dinner",
            "status": "open",
            "allow_multiple": false,
            "created_by": "33333333-3333-3333-3333-333333333333",
            "created_at": "2025-06-01T10:00:00+00:00",
            "updated_at": "2025-06-01T12:00:00+00:00",
            "closed_at": null,
            "options": [],
            "profile": null
        }
        """.data(using: .utf8)!

        let poll = try Self.supabaseDecoder.decode(Poll.self, from: json)

        #expect(poll.id == UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        #expect(poll.tripId == UUID(uuidString: "22222222-2222-2222-2222-222222222222"))
        #expect(poll.title == "Where should we eat?")
        #expect(poll.description == "Pick a restaurant for Friday dinner")
        #expect(poll.status == .open)
        #expect(poll.allowMultiple == false)
        #expect(poll.createdBy == UUID(uuidString: "33333333-3333-3333-3333-333333333333"))
        #expect(poll.createdAt != nil)
        #expect(poll.updatedAt != nil)
        #expect(poll.closedAt == nil)
        #expect(poll.isOpen == true)
    }

    @Test("Decodes poll with minimal fields and defaults")
    func decodeMinimalPoll() throws {
        let json = """
        {
            "id": "11111111-1111-1111-1111-111111111111",
            "trip_id": "22222222-2222-2222-2222-222222222222",
            "title": "Quick poll",
            "created_by": "33333333-3333-3333-3333-333333333333"
        }
        """.data(using: .utf8)!

        let poll = try Self.supabaseDecoder.decode(Poll.self, from: json)

        #expect(poll.title == "Quick poll")
        #expect(poll.description == nil)
        #expect(poll.status == .open) // default
        #expect(poll.allowMultiple == false) // default
        #expect(poll.closedAt == nil)
        #expect(poll.options == nil)
        #expect(poll.profile == nil)
    }

    @Test("Decodes a closed poll")
    func decodeClosedPoll() throws {
        let json = """
        {
            "id": "11111111-1111-1111-1111-111111111111",
            "trip_id": "22222222-2222-2222-2222-222222222222",
            "title": "Closed poll",
            "status": "closed",
            "created_by": "33333333-3333-3333-3333-333333333333",
            "closed_at": "2025-06-02T18:00:00+00:00"
        }
        """.data(using: .utf8)!

        let poll = try Self.supabaseDecoder.decode(Poll.self, from: json)

        #expect(poll.status == .closed)
        #expect(poll.isOpen == false)
        #expect(poll.closedAt != nil)
    }

    // MARK: - Poll Computed Properties

    @Test("Poll.isOpen reflects status")
    func pollIsOpen() {
        let openPoll = Poll(tripId: UUID(), title: "Test", status: .open, createdBy: UUID())
        let closedPoll = Poll(tripId: UUID(), title: "Test", status: .closed, createdBy: UUID())

        #expect(openPoll.isOpen == true)
        #expect(closedPoll.isOpen == false)
    }

    @Test("Poll.totalVotes sums all option vote counts")
    func pollTotalVotes() {
        let vote1 = PollVote(pollId: UUID(), optionId: UUID(), userId: UUID())
        let vote2 = PollVote(pollId: UUID(), optionId: UUID(), userId: UUID())
        let vote3 = PollVote(pollId: UUID(), optionId: UUID(), userId: UUID())

        let option1 = PollOption(pollId: UUID(), title: "A", votes: [vote1, vote2])
        let option2 = PollOption(pollId: UUID(), title: "B", votes: [vote3])

        let poll = Poll(tripId: UUID(), title: "Test", createdBy: UUID(), options: [option1, option2])

        #expect(poll.totalVotes == 3)
    }

    @Test("Poll.totalVotes returns 0 when no options")
    func pollTotalVotesEmpty() {
        let poll = Poll(tripId: UUID(), title: "Test", createdBy: UUID(), options: nil)
        #expect(poll.totalVotes == 0)

        let poll2 = Poll(tripId: UUID(), title: "Test", createdBy: UUID(), options: [])
        #expect(poll2.totalVotes == 0)
    }

    @Test("Poll.sortedOptions orders by sortOrder")
    func pollSortedOptions() {
        let optA = PollOption(pollId: UUID(), title: "A", sortOrder: 2)
        let optB = PollOption(pollId: UUID(), title: "B", sortOrder: 0)
        let optC = PollOption(pollId: UUID(), title: "C", sortOrder: 1)

        let poll = Poll(tripId: UUID(), title: "Test", createdBy: UUID(), options: [optA, optB, optC])

        let sorted = poll.sortedOptions
        #expect(sorted[0].title == "B")
        #expect(sorted[1].title == "C")
        #expect(sorted[2].title == "A")
    }

    // MARK: - PollOption Decoding

    @Test("Decodes a poll option from JSON")
    func decodePollOption() throws {
        let json = """
        {
            "id": "44444444-4444-4444-4444-444444444444",
            "poll_id": "11111111-1111-1111-1111-111111111111",
            "title": "Italian place",
            "sort_order": 0,
            "created_at": "2025-06-01T10:00:00+00:00",
            "votes": []
        }
        """.data(using: .utf8)!

        let option = try Self.supabaseDecoder.decode(PollOption.self, from: json)

        #expect(option.id == UUID(uuidString: "44444444-4444-4444-4444-444444444444"))
        #expect(option.pollId == UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        #expect(option.title == "Italian place")
        #expect(option.sortOrder == 0)
        #expect(option.createdAt != nil)
        #expect(option.voteCount == 0)
    }

    @Test("PollOption.voteCount returns correct count")
    func optionVoteCount() {
        let vote1 = PollVote(pollId: UUID(), optionId: UUID(), userId: UUID())
        let vote2 = PollVote(pollId: UUID(), optionId: UUID(), userId: UUID())

        let option = PollOption(pollId: UUID(), title: "Test", votes: [vote1, vote2])
        #expect(option.voteCount == 2)

        let emptyOption = PollOption(pollId: UUID(), title: "Test", votes: nil)
        #expect(emptyOption.voteCount == 0)
    }

    @Test("PollOption.votePercentage calculates correctly")
    func optionVotePercentage() {
        let vote = PollVote(pollId: UUID(), optionId: UUID(), userId: UUID())
        let option = PollOption(pollId: UUID(), title: "Test", votes: [vote])

        #expect(option.votePercentage(totalVotes: 4) == 0.25)
        #expect(option.votePercentage(totalVotes: 0) == 0)
    }

    @Test("PollOption.hasVote(by:) detects user votes")
    func optionHasVote() {
        let userId = UUID()
        let otherUserId = UUID()

        let vote = PollVote(pollId: UUID(), optionId: UUID(), userId: userId)
        let option = PollOption(pollId: UUID(), title: "Test", votes: [vote])

        #expect(option.hasVote(by: userId) == true)
        #expect(option.hasVote(by: otherUserId) == false)
    }

    @Test("PollOption.hasVote returns false when no votes")
    func optionHasVoteEmpty() {
        let option = PollOption(pollId: UUID(), title: "Test", votes: nil)
        #expect(option.hasVote(by: UUID()) == false)
    }

    // MARK: - PollVote Decoding

    @Test("Decodes a poll vote from JSON")
    func decodePollVote() throws {
        let json = """
        {
            "id": "55555555-5555-5555-5555-555555555555",
            "poll_id": "11111111-1111-1111-1111-111111111111",
            "option_id": "44444444-4444-4444-4444-444444444444",
            "user_id": "33333333-3333-3333-3333-333333333333",
            "created_at": "2025-06-01T14:30:00+00:00"
        }
        """.data(using: .utf8)!

        let vote = try Self.supabaseDecoder.decode(PollVote.self, from: json)

        #expect(vote.id == UUID(uuidString: "55555555-5555-5555-5555-555555555555"))
        #expect(vote.pollId == UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        #expect(vote.optionId == UUID(uuidString: "44444444-4444-4444-4444-444444444444"))
        #expect(vote.userId == UUID(uuidString: "33333333-3333-3333-3333-333333333333"))
        #expect(vote.createdAt != nil)
        #expect(vote.profile == nil)
    }

    // MARK: - Poll Initializer

    @Test("Poll initializer sets all fields")
    func pollInit() {
        let tripId = UUID()
        let userId = UUID()

        let poll = Poll(
            tripId: tripId,
            title: "Where to go?",
            description: "Pick one",
            status: .open,
            allowMultiple: true,
            createdBy: userId
        )

        #expect(poll.tripId == tripId)
        #expect(poll.title == "Where to go?")
        #expect(poll.description == "Pick one")
        #expect(poll.status == .open)
        #expect(poll.allowMultiple == true)
        #expect(poll.createdBy == userId)
    }

    @Test("Poll defaults: open status, no multiple, nil optionals")
    func pollDefaults() {
        let poll = Poll(tripId: UUID(), title: "Test", createdBy: UUID())

        #expect(poll.status == .open)
        #expect(poll.allowMultiple == false)
        #expect(poll.description == nil)
        #expect(poll.closedAt == nil)
        #expect(poll.options == nil)
        #expect(poll.profile == nil)
    }

    // MARK: - Deadlines

    // The database marks a poll closed on a schedule, a minute or more
    // behind the clock. The group was told a time, so voting has to stop at
    // that time, not whenever the status catches up.
    @Test("Voting stops at the deadline even while the status still says open")
    func deadlineClosesVoting() {
        let deadline = Date(timeIntervalSince1970: 1_800_000_000)
        let poll = Poll(tripId: UUID(), title: "Dinner tonight", status: .open, createdBy: UUID(), closesAt: deadline)

        #expect(poll.isOpen(at: deadline.addingTimeInterval(-1)) == true)
        #expect(poll.isOpen(at: deadline) == false)
        #expect(poll.isOpen(at: deadline.addingTimeInterval(3_600)) == false)
    }

    // A deadline is optional. Polls made before deadlines existed have none
    // and must not close by themselves.
    @Test("A poll with no deadline stays open until someone closes it")
    func noDeadlineStaysOpen() {
        let poll = Poll(tripId: UUID(), title: "Which month?", status: .open, createdBy: UUID())
        #expect(poll.isOpen(at: .distantFuture) == true)
    }

    // The lead can settle a poll before time runs out.
    @Test("Closing a poll early wins over a deadline still ahead")
    func closedEarlyStaysClosed() {
        let poll = Poll(tripId: UUID(), title: "Test", status: .closed, createdBy: UUID(), closesAt: .distantFuture)
        #expect(poll.isOpen(at: Date()) == false)
    }

    @Test("Decodes the deadline, and its absence as no deadline")
    func decodeDeadline() throws {
        func json(_ extra: String) -> Data {
            """
            {
                "id": "11111111-1111-1111-1111-111111111111",
                "trip_id": "22222222-2222-2222-2222-222222222222",
                "title": "Dinner tonight",
                "created_by": "33333333-3333-3333-3333-333333333333"\(extra)
            }
            """.data(using: .utf8)!
        }

        let timed = try Self.supabaseDecoder.decode(Poll.self, from: json(#", "closes_at": "2026-11-20T19:00:00+00:00""#))
        #expect(timed.closesAt == ISO8601DateFormatter().date(from: "2026-11-20T19:00:00Z"))

        let untimed = try Self.supabaseDecoder.decode(Poll.self, from: json(""))
        #expect(untimed.closesAt == nil)
    }

    // Planning choices can wait for everyone to weigh in. On the trip the
    // question is where to go today, and a three-day vote answers it too late.
    @Test("The suggested deadline is three days while planning and three hours on the trip")
    func suggestedDeadline() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(4 * 86_400)
        let trip = Trip(
            id: UUID(), createdBy: UUID(), title: "Lisbon", destination: "Lisbon, Portugal",
            startDate: start, endDate: end, status: .active, isPublic: false,
            createdAt: nil, updatedAt: nil
        )

        #expect(PollDeadline.suggested(for: trip, now: start.addingTimeInterval(-86_400)) == .threeDays)
        #expect(PollDeadline.suggested(for: trip, now: start) == .threeHours)
        // The end date marks the start of the last day, and that day is still the trip.
        #expect(PollDeadline.suggested(for: trip, now: end.addingTimeInterval(12 * 3_600)) == .threeHours)
        #expect(PollDeadline.suggested(for: trip, now: end.addingTimeInterval(2 * 86_400)) == .threeDays)
    }

    @Test("A trip without dates gets the planning deadline")
    func suggestedDeadlineWithoutDates() {
        let trip = Trip(
            id: UUID(), createdBy: UUID(), title: "Someday", destination: "Tokyo, Japan",
            startDate: nil, endDate: nil, status: .planning, isPublic: false,
            createdAt: nil, updatedAt: nil
        )
        #expect(PollDeadline.suggested(for: trip, now: Date()) == .threeDays)
    }

    @Test("Each deadline choice closes the poll that long after it is created")
    func deadlineChoices() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(PollDeadline.none.closesAt(from: now) == nil)
        #expect(PollDeadline.oneHour.closesAt(from: now) == now.addingTimeInterval(3_600))
        #expect(PollDeadline.threeHours.closesAt(from: now) == now.addingTimeInterval(10_800))
        #expect(PollDeadline.oneDay.closesAt(from: now) == now.addingTimeInterval(86_400))
        #expect(PollDeadline.threeDays.closesAt(from: now) == now.addingTimeInterval(259_200))
    }

    // "No deadline" must reach the database as no value at all. A null sent
    // by mistake is harmless, but a missing key is what keeps the choice
    // from ever being read as a time.
    @Test("A poll with no deadline sends no closes_at, and one with a deadline does")
    func createPollPayloadDeadline() throws {
        func keys(closesAt: Date?) throws -> [String: Any] {
            let payload = CreatePollPayload(
                tripId: UUID(), title: "Best beach?", description: nil,
                allowMultiple: false, createdBy: UUID(), closesAt: closesAt
            )
            return try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as! [String: Any]
        }

        #expect(try keys(closesAt: nil)["closes_at"] == nil)
        #expect(try keys(closesAt: Date())["closes_at"] != nil)
        #expect(try keys(closesAt: Date())["closesAt"] == nil)
    }

    // MARK: - Outcome and turnout

    private static func option(_ title: String, poll: UUID, order: Int, voters: [UUID]) -> PollOption {
        let id = UUID()
        return PollOption(
            id: id, pollId: poll, title: title, sortOrder: order,
            votes: voters.map { PollVote(pollId: poll, optionId: id, userId: $0) }
        )
    }

    // The Decided card names one pick. It must be the option with the most
    // votes, wherever it sits in the list.
    @Test("The option with the most votes is the group's pick")
    func outcomeWinner() throws {
        let pollId = UUID()
        let poll = Poll(id: pollId, tripId: UUID(), title: "Dinner", createdBy: UUID(), options: [
            Self.option("Ramen", poll: pollId, order: 0, voters: [UUID()]),
            Self.option("Sushi", poll: pollId, order: 1, voters: [UUID(), UUID(), UUID()]),
        ])

        guard case .winner(let pick) = poll.outcome else {
            Issue.record("Expected a winner, got \(poll.outcome)")
            return
        }
        #expect(pick.title == "Sushi")
    }

    // Calling the first of two level options the winner would announce a
    // decision the group never made. A tie has to be shown as a tie.
    @Test("Level options are a tie, not a win for whichever comes first")
    func outcomeTie() {
        let pollId = UUID()
        let poll = Poll(id: pollId, tripId: UUID(), title: "Which day?", createdBy: UUID(), options: [
            Self.option("Saturday", poll: pollId, order: 0, voters: [UUID(), UUID()]),
            Self.option("Sunday", poll: pollId, order: 1, voters: [UUID(), UUID()]),
            Self.option("Monday", poll: pollId, order: 2, voters: [UUID()]),
        ])

        guard case .tie(let level) = poll.outcome else {
            Issue.record("Expected a tie, got \(poll.outcome)")
            return
        }
        #expect(level.map(\.title) == ["Saturday", "Sunday"])
    }

    @Test("A poll nobody voted on has no pick")
    func outcomeNoVotes() {
        let pollId = UUID()
        let poll = Poll(id: pollId, tripId: UUID(), title: "Test", createdBy: UUID(), options: [
            Self.option("A", poll: pollId, order: 0, voters: []),
            Self.option("B", poll: pollId, order: 1, voters: []),
        ])

        guard case .noVotes = poll.outcome else {
            Issue.record("Expected no votes, got \(poll.outcome)")
            return
        }
    }

    // "5 of 7 voted" counts people. In a multiple-choice poll one person
    // can cast several votes and must still count once.
    @Test("Turnout counts each person once however many options they chose")
    func voterIdsAreDistinct() {
        let pollId = UUID()
        let amara = UUID()
        let kemi = UUID()
        let poll = Poll(id: pollId, tripId: UUID(), title: "Activities", allowMultiple: true, createdBy: UUID(), options: [
            Self.option("Boat", poll: pollId, order: 0, voters: [amara, kemi]),
            Self.option("Hike", poll: pollId, order: 1, voters: [amara]),
        ])

        #expect(poll.totalVotes == 3)
        #expect(poll.voterIds == [amara, kemi])
    }

    // A poll set to close in three days should say so when it is created.
    // Rounding down would show "2d left" one second later.
    @Test("The countdown rounds to the nearest unit and ends at the deadline")
    func timeLeftText() {
        let deadline = Date(timeIntervalSince1970: 1_800_000_000)
        let poll = Poll(tripId: UUID(), title: "Test", createdBy: UUID(), closesAt: deadline)

        #expect(poll.timeLeftText(at: deadline.addingTimeInterval(-3 * 86_400 + 5)) == "3d left")
        #expect(poll.timeLeftText(at: deadline.addingTimeInterval(-3 * 3_600 + 5)) == "3h left")
        #expect(poll.timeLeftText(at: deadline.addingTimeInterval(-45 * 60)) == "45m left")
        #expect(poll.timeLeftText(at: deadline.addingTimeInterval(-30)) == "<1m left")
        #expect(poll.timeLeftText(at: deadline) == nil)

        let noDeadline = Poll(tripId: UUID(), title: "Test", createdBy: UUID())
        #expect(noDeadline.timeLeftText(at: Date()) == nil)
    }

    // MARK: - Instant votes

    // The card shows a vote the moment it is tapped, before the server has
    // answered. What it shows has to match what the server will store.

    @Test("In a single-choice poll a new choice replaces the old one")
    func toggleMovesSingleChoiceVote() {
        let pollId = UUID()
        let me = UUID()
        let ramen = Self.option("Ramen", poll: pollId, order: 0, voters: [me])
        let sushi = Self.option("Sushi", poll: pollId, order: 1, voters: [UUID()])
        let poll = Poll(id: pollId, tripId: UUID(), title: "Dinner", createdBy: UUID(), options: [ramen, sushi])

        let after = poll.togglingVote(by: me, profile: nil, on: sushi.id)

        #expect(after.sortedOptions[0].hasVote(by: me) == false)
        #expect(after.sortedOptions[1].hasVote(by: me) == true)
        #expect(after.sortedOptions[1].voteCount == 2)
        #expect(after.totalVotes == 2)
    }

    @Test("In a multiple-choice poll a new choice keeps the earlier ones")
    func toggleAddsMultipleChoiceVote() {
        let pollId = UUID()
        let me = UUID()
        let boat = Self.option("Boat", poll: pollId, order: 0, voters: [me])
        let hike = Self.option("Hike", poll: pollId, order: 1, voters: [])
        let poll = Poll(id: pollId, tripId: UUID(), title: "Activities", allowMultiple: true, createdBy: UUID(), options: [boat, hike])

        let after = poll.togglingVote(by: me, profile: nil, on: hike.id)

        #expect(after.sortedOptions[0].hasVote(by: me) == true)
        #expect(after.sortedOptions[1].hasVote(by: me) == true)
    }

    @Test("Tapping your own choice takes the vote back and leaves other votes alone")
    func toggleRemovesOwnVote() {
        let pollId = UUID()
        let me = UUID()
        let friend = UUID()
        let ramen = Self.option("Ramen", poll: pollId, order: 0, voters: [me, friend])
        let poll = Poll(id: pollId, tripId: UUID(), title: "Dinner", createdBy: UUID(), options: [ramen])

        let after = poll.togglingVote(by: me, profile: nil, on: ramen.id)

        #expect(after.sortedOptions[0].hasVote(by: me) == false)
        #expect(after.sortedOptions[0].hasVote(by: friend) == true)
    }

    // MARK: - Kinds and places

    @Test("Decodes the poll kind, and a poll saved before kinds existed as a text poll")
    func decodesKind() throws {
        func poll(_ kindField: String) throws -> Poll {
            let json = """
            {"id":"\(UUID().uuidString)","trip_id":"\(UUID().uuidString)","title":"Dinner",
             "created_by":"\(UUID().uuidString)"\(kindField)}
            """
            return try Self.supabaseDecoder.decode(Poll.self, from: Data(json.utf8))
        }

        #expect(try poll(#","kind":"place""#).kind == .place)
        #expect(try poll(#","kind":"yes_no""#).kind == .yesNo)
        #expect(try poll("").kind == .text)
        // A kind added by a newer build must not empty the whole polls list.
        #expect(try poll(#","kind":"ranked""#).kind == .text)
    }

    @Test("An option carries its place, and one without coordinates has none")
    func decodesOptionPlace() throws {
        let json = """
        {"id":"\(UUID().uuidString)","poll_id":"\(UUID().uuidString)","title":"Time Out Market",
         "location_name":"Av. 24 de Julho, Lisbon","latitude":38.7069,"longitude":-9.1459,"category":"food"}
        """
        let option = try Self.supabaseDecoder.decode(PollOption.self, from: Data(json.utf8))

        #expect(option.hasPlace)
        #expect(option.locationName == "Av. 24 de Julho, Lisbon")
        #expect(option.category == .food)
        #expect(!PollOption(pollId: UUID(), title: "Somewhere nice").hasPlace)
    }

    // MARK: - Group pick

    /// A closed poll where each option has the given number of votes.
    private static func decided(
        votes: [Int],
        pickedIndex: Int? = nil,
        added: Bool = false,
        dismissed: Bool = false
    ) -> Poll {
        let pollId = UUID()
        let options = votes.enumerated().map { index, count in
            PollOption(
                pollId: pollId,
                title: "Option \(index)",
                sortOrder: index,
                votes: (0..<count).map { _ in
                    PollVote(pollId: pollId, optionId: UUID(), userId: UUID())
                }
            )
        }
        return Poll(
            id: pollId,
            tripId: UUID(),
            title: "Dinner",
            status: .closed,
            createdBy: UUID(),
            pickedOptionId: pickedIndex.map { options[$0].id },
            addedActivityId: added ? UUID() : nil,
            pickDismissedAt: dismissed ? Date() : nil,
            options: options
        )
    }

    @Test("A clear winner is ready to add without anyone choosing it")
    func clearWinnerIsReady() {
        guard case .ready(let pick) = Self.decided(votes: [1, 3, 0]).pickState else {
            Issue.record("Expected the winner to be ready")
            return
        }
        #expect(pick.title == "Option 1")
    }

    @Test("A tie waits for an organiser, and offers only the options that tied")
    func tieNeedsBreaking() {
        guard case .needsTieBreak(let leaders) = Self.decided(votes: [2, 2, 1]).pickState else {
            Issue.record("Expected a tie to need breaking")
            return
        }
        #expect(leaders.map(\.title) == ["Option 0", "Option 1"])
    }

    @Test("The organiser's choice settles a tie")
    func tieBrokenByChoice() {
        guard case .ready(let pick) = Self.decided(votes: [2, 2, 1], pickedIndex: 1).pickState else {
            Issue.record("Expected the chosen option to be the pick")
            return
        }
        #expect(pick.title == "Option 1")
    }

    @Test("A choice outside the tie does not override the group's votes")
    func choiceOutsideTieIgnored() {
        // Option 2 lost. Choosing it must not make it the pick.
        guard case .needsTieBreak = Self.decided(votes: [2, 2, 1], pickedIndex: 2).pickState else {
            Issue.record("A losing option must not become the pick")
            return
        }
    }

    @Test("A poll nobody voted on leaves nothing to add")
    func noVotesNoPick() {
        guard case .none = Self.decided(votes: [0, 0]).pickState else {
            Issue.record("Expected no pick without votes")
            return
        }
    }

    @Test("A pick in the itinerary reads as added, even if it was dismissed before")
    func addedWinsOverDismissed() {
        guard case .added = Self.decided(votes: [3, 1], added: true, dismissed: true).pickState else {
            Issue.record("Expected the pick to read as added")
            return
        }
        guard case .dismissed = Self.decided(votes: [3, 1], dismissed: true).pickState else {
            Issue.record("Expected the pick to read as dismissed")
            return
        }
    }

    // MARK: - Options by kind

    private static let market = PollPlace(
        name: "Time Out Market", address: "Av. 24 de Julho, Lisbon",
        latitude: 38.7069, longitude: -9.1459, category: .food
    )
    private static let bistro = PollPlace(
        name: "Bairro do Avillez", address: nil,
        latitude: 38.7115, longitude: -9.1420, category: .food
    )

    @Test("A text poll saves the typed options, in order, without the blanks")
    func textOptions() {
        let options = CreatePollOptionPayload.options(
            for: .text, pollId: UUID(), texts: ["  Pizza ", "", "Sushi"], places: [Self.market], yesNoPlace: nil
        )
        #expect(options.map(\.title) == ["Pizza", "Sushi"])
        #expect(options.map(\.sortOrder) == [0, 1])
        // Places left over from another kind must not leak into a text poll.
        #expect(options.allSatisfy { $0.latitude == nil && !$0.writesPlaceFields })
    }

    @Test("A yes or no poll is always Yes then No, with its place on Yes")
    func yesNoOptions() {
        let options = CreatePollOptionPayload.options(
            for: .yesNo, pollId: UUID(), texts: ["ignored", "also ignored"], places: [], yesNoPlace: Self.market
        )
        #expect(options.map(\.title) == ["Yes", "No"])
        #expect(options[0].locationName == "Time Out Market")
        #expect(options[0].latitude == 38.7069)
        #expect(options[1].latitude == nil)
        // One has a place and one has not, so both must write the same keys.
        #expect(options.allSatisfy { $0.writesPlaceFields })
    }

    @Test("A yes or no poll about no place sends no place fields")
    func yesNoWithoutPlace() {
        let options = CreatePollOptionPayload.options(
            for: .yesNo, pollId: UUID(), texts: [], places: [], yesNoPlace: nil
        )
        #expect(options.map(\.title) == ["Yes", "No"])
        #expect(options.allSatisfy { !$0.writesPlaceFields })
    }

    @Test("A place poll has one option per place, named after it and carrying where it is")
    func placeOptions() {
        let options = CreatePollOptionPayload.options(
            for: .place, pollId: UUID(), texts: ["ignored"], places: [Self.market, Self.bistro], yesNoPlace: nil
        )
        #expect(options.map(\.title) == ["Time Out Market", "Bairro do Avillez"])
        #expect(options.map(\.locationName) == ["Time Out Market", "Bairro do Avillez"])
        #expect(options[1].longitude == -9.1420)
        #expect(options.allSatisfy { $0.category == .food && $0.writesPlaceFields })
    }

    @Test("The same place from two search results counts once, and a different branch does not")
    func samePlace() {
        let again = PollPlace(name: "time out market", address: nil,
                              latitude: 38.70692, longitude: -9.14588, category: .activity)
        let otherBranch = PollPlace(name: "Time Out Market", address: nil,
                                    latitude: 40.7128, longitude: -74.0060, category: .food)
        #expect(Self.market.isSamePlace(as: again))
        #expect(!Self.market.isSamePlace(as: otherBranch))
        #expect(!Self.market.isSamePlace(as: Self.bistro))
    }

    @Test("Only an answer with a place can go into the itinerary from a yes or no poll")
    func yesNoAddability() {
        let pollId = UUID()
        let yes = PollOption(pollId: pollId, title: "Yes", sortOrder: 0,
                             locationName: "Time Out Market", latitude: 38.7069, longitude: -9.1459)
        let no = PollOption(pollId: pollId, title: "No", sortOrder: 1)
        let yesNo = Poll(id: pollId, tripId: UUID(), title: "Dinner here?", createdBy: UUID(),
                         kind: .yesNo, options: [no, yes])
        let text = Poll(tripId: UUID(), title: "Dinner", createdBy: UUID(), options: [no])

        #expect(yesNo.canAddToItinerary(yes))
        // "No" as an itinerary activity would be nonsense.
        #expect(!yesNo.canAddToItinerary(no))
        // A typed option has no place either, but it names a plan.
        #expect(text.canAddToItinerary(no))

        #expect(yesNo.subjectPlace?.locationName == "Time Out Market")
        #expect(text.subjectPlace == nil)
    }

    // MARK: - Adding the pick to a day

    @Test("The pick is offered the day whose stops are nearest, not the first day")
    func nearestDayIsSuggested() {
        let tripId = UUID()
        func day(_ number: Int, stops: [(Double, Double)?]) -> ItineraryDay {
            let dayId = UUID()
            return ItineraryDay(
                id: dayId, tripId: tripId, dayNumber: number,
                activities: stops.map { stop in
                    Activity(dayId: dayId, title: "Stop", latitude: stop?.0, longitude: stop?.1)
                }
            )
        }
        // Le Marais, where the pick is.
        let pick = PollOption(pollId: UUID(), title: "Breizh Café", latitude: 48.8606, longitude: 2.3619)

        let versailles = day(1, stops: [(48.8049, 2.1204)])
        let marais = day(2, stops: [(48.8049, 2.1204), (48.8600, 2.3600)])
        let unmapped = day(3, stops: [nil])
        let empty = day(4, stops: [])

        // Day 2 has one stop far away and one round the corner: the near one counts.
        #expect(pick.nearestDay(in: [versailles, marais, unmapped, empty])?.dayNumber == 2)
        // With nothing on the map there is nothing to be near, so no day is pushed.
        #expect(pick.nearestDay(in: [unmapped, empty]) == nil)
        // A typed option has no place to measure from.
        #expect(PollOption(pollId: UUID(), title: "Pizza").nearestDay(in: [versailles, marais]) == nil)
    }

    @Test("Two days equally near go to the earlier one")
    func nearestDayTieGoesEarlier() {
        let tripId = UUID()
        func day(_ number: Int) -> ItineraryDay {
            let dayId = UUID()
            return ItineraryDay(id: dayId, tripId: tripId, dayNumber: number, activities: [
                Activity(dayId: dayId, title: "Stop", latitude: 48.86, longitude: 2.36)
            ])
        }
        let pick = PollOption(pollId: UUID(), title: "Breizh Café", latitude: 48.8606, longitude: 2.3619)
        #expect(pick.nearestDay(in: [day(3), day(1), day(2)])?.dayNumber == 1)
    }

    @Test("A yes answer goes into the itinerary under its place's name, not the word Yes")
    func activityTitleForPick() {
        let pollId = UUID()
        let yes = PollOption(pollId: pollId, title: "Yes", locationName: "Time Out Market",
                             latitude: 38.7069, longitude: -9.1459)
        let place = PollOption(pollId: pollId, title: "Breizh Café", locationName: "Breizh Café",
                               latitude: 48.8606, longitude: 2.3619)
        let yesNo = Poll(tripId: UUID(), title: "Dinner here?", createdBy: UUID(), kind: .yesNo)
        let places = Poll(tripId: UUID(), title: "Dinner", createdBy: UUID(), kind: .place)

        #expect(yesNo.activityTitle(for: yes) == "Time Out Market")
        #expect(places.activityTitle(for: place) == "Breizh Café")
        #expect(places.activityTitle(for: PollOption(pollId: pollId, title: "Pizza")) == "Pizza")
    }

    // MARK: - Suggest for us

    private static let tripA = UUID()
    private static let tripB = UUID()
    private static let tripC = UUID()
    private static let traveller = UUID()

    private static func stop(
        _ title: String, _ latitude: Double = 48.8630, _ longitude: Double = 2.3640,
        trip: UUID = tripA, by creator: UUID = traveller
    ) -> SharedTripStop {
        SharedTripStop(title: title, latitude: latitude, longitude: longitude, tripId: trip, createdBy: creator)
    }

    private static func suggestion(
        _ name: String, _ latitude: Double, trips: Set<UUID> = [],
        type: MKPointOfInterestCategory? = nil
    ) -> PlaceSuggestion {
        PlaceSuggestion(
            place: PollPlace(name: name, address: nil, latitude: latitude, longitude: 2.36, category: .activity),
            tripIds: trips, placeType: type
        )
    }

    @Test("Interests are counted per member, so one keen member cannot outweigh the group")
    func groupInterestsCountMembers() {
        let group = GroupInterests(memberInterests: [
            ["food", "food", "Nightlife"],   // listing food twice is still one member
            ["food", "culture"],
            ["surfing"],                     // not an interest the app knows
            [],
        ])

        #expect(group.memberCount == 4)
        #expect(group.counts[.food] == 2)
        #expect(group.counts[.nightlife] == 1)
        #expect(group.share(of: .food) == 0.5)
        #expect(group.share(of: .beach) == 0)
        // Most shared first. Culture and nightlife are level and keep the
        // order the app lists interests in, so the result never flickers.
        #expect(group.ranked == [.food, .culture, .nightlife])
    }

    @Test("A group with no members has no shares rather than a division by zero")
    func groupInterestsEmpty() {
        let group = GroupInterests(memberInterests: [])
        #expect(group.share(of: .food) == 0)
        #expect(group.ranked.isEmpty)
    }

    @Test("Budget and luxury describe spending, not a kind of place, so they never rank a place up")
    func spendingInterestsMatchNoPlace() {
        #expect(TravelInterest.budget.placeTypes.isEmpty)
        #expect(TravelInterest.luxury.placeTypes.isEmpty)
        #expect(TravelInterest.culture.placeTypes.contains(.museum))
    }

    @Test("A descriptive itinerary title still names its place")
    func namesAgreeAcrossDescriptions() {
        // Shared itineraries title stops like this. The place is the part
        // the map has to find, accents or not.
        #expect(PlaceMatch.namesAgree("Afternoon coffee at Café Charlot", "Cafe Charlot"))
        #expect(PlaceMatch.namesAgree("Musée d'Orsay", "musee d orsay"))
    }

    @Test("Names agree on whole words only, so a different place is not confirmed by accident")
    func namesDisagree() {
        #expect(!PlaceMatch.namesAgree("Café Charlot", "Café Charlotte"))
        #expect(!PlaceMatch.namesAgree("Seine river cruise", "Bateaux Parisiens"))
        // "Le" is in half the titles in Paris. It confirms nothing.
        #expect(!PlaceMatch.namesAgree("Le Comptoir du Relais", "Le"))
        #expect(!PlaceMatch.namesAgree("", "Café Charlot"))
    }

    @Test("A suggestion is confirmed only by a place of that name near where it was said to be")
    func confirmationNeedsNameAndDistance() {
        let candidate = PlaceCandidate(name: "Café Charlot", latitude: 48.8630, longitude: 2.3640, tripIds: [])
        let nearby = CLLocationCoordinate2D(latitude: 48.8634, longitude: 2.3625)
        // About five kilometres off: a namesake, or a made-up location.
        let acrossTown = CLLocationCoordinate2D(latitude: 48.8200, longitude: 2.3200)

        #expect(PlaceMatch.confirms(candidate, mapName: "Café Charlot", mapCoordinate: nearby))
        #expect(!PlaceMatch.confirms(candidate, mapName: "Café Charlot", mapCoordinate: acrossTown))
        #expect(!PlaceMatch.confirms(candidate, mapName: "Le Mary Celeste", mapCoordinate: nearby))
    }

    @Test("A place the map names in its own words is still confirmed, but only at the stated spot")
    func confirmationAcceptsTheMapsWording() {
        // On an English phone the map answers "Musée Rodin" with "Rodin
        // Museum". Dropping those cost three of eight AI suggestions in Paris.
        let rodin = PlaceCandidate(name: "Musée Rodin", latitude: 48.8553, longitude: 2.3158, tripIds: [])
        let atTheSpot = CLLocationCoordinate2D(latitude: 48.8554, longitude: 2.3159)
        let sixHundredMetresOff = CLLocationCoordinate2D(latitude: 48.8607, longitude: 2.3158)

        #expect(PlaceMatch.confirms(rodin, mapName: "Rodin Museum", mapCoordinate: atTheSpot))
        // Different wording proves less than the same name, so it is not
        // given the wide margin an exact name gets.
        #expect(!PlaceMatch.confirms(rodin, mapName: "Rodin Museum", mapCoordinate: sixHundredMetresOff))

        #expect(PlaceMatch.namesShareSubject("Musée de l'Orangerie", "Orangerie Museum"))
        #expect(PlaceMatch.namesShareSubject("Musée Picasso Paris", "Musée national Picasso-Paris"))
    }

    @Test("Two places of the same kind side by side are not taken for each other")
    func sharedKindWordIsNotASharedSubject() {
        // "Hôtel" and "Café" say what a place is, not which one. If they
        // counted, a made-up hotel would be confirmed by the real one next door.
        let hotel = PlaceCandidate(name: "Hôtel Jeanne d'Arc", latitude: 48.8553, longitude: 2.3620, tripIds: [])
        let nextDoor = CLLocationCoordinate2D(latitude: 48.8554, longitude: 2.3621)

        #expect(!PlaceMatch.confirms(hotel, mapName: "Hôtel de Jobo", mapCoordinate: nextDoor))
        #expect(!PlaceMatch.namesShareSubject("Café de Flore", "Les Deux Magots"))
        // A name with nothing but kind words and short words has no subject.
        #expect(!PlaceMatch.namesShareSubject("Le Café", "Le Café du Parc"))
    }

    @Test("A run for one kind of place only offers that kind")
    func kindAcceptsMatchingPlaces() {
        #expect(PlaceSuggestionKind.food.accepts(.restaurant))
        #expect(!PlaceSuggestionKind.food.accepts(.museum))
        #expect(PlaceSuggestionKind.accommodation.accepts(.hotel))
        #expect(!PlaceSuggestionKind.accommodation.accepts(.restaurant))
        #expect(PlaceSuggestionKind.activity.accepts(.museum))
        // Bars are where a group goes for a drink, even though the
        // itinerary files them under things to do.
        #expect(PlaceSuggestionKind.food.accepts(.nightlife))
        // The map has no type for many small places. Whoever suggested
        // one was asked for this kind, so it is kept.
        #expect(PlaceSuggestionKind.food.accepts(nil))
    }

    @Test("Places in more shared trips are looked up first")
    func sharedCandidatesByPopularity() {
        let candidates = PlaceCandidate.fromSharedTrips([
            Self.stop("Chez Janou", 48.8570, 2.3660, trip: Self.tripA),
            Self.stop("Breizh Café", trip: Self.tripA),
            Self.stop("breizh cafe", 48.8632, 2.3641, trip: Self.tripB),
            Self.stop("Septime", 48.8530, 2.3810, trip: Self.tripC),
        ], limit: 2)

        // The limit caps map lookups, so the popular place must survive it.
        #expect(candidates.map(\.name) == ["Breizh Café", "Chez Janou"])
        #expect(candidates[0].tripIds == [Self.tripA, Self.tripB])
    }

    @Test("One trip listing a place twice does not make it look popular")
    func sharedCandidatesCountTripsOnce() {
        let candidates = PlaceCandidate.fromSharedTrips([
            Self.stop("Breizh Café", trip: Self.tripA),
            Self.stop("Breizh Café", trip: Self.tripA),
        ], limit: 8)

        #expect(candidates.count == 1)
        #expect(candidates[0].tripIds.count == 1)
    }

    @Test("Same name in another part of town is a different place")
    func sharedCandidatesKeepBranchesApart() {
        let candidates = PlaceCandidate.fromSharedTrips([
            Self.stop("Breizh Café", 48.8630, 2.3640, trip: Self.tripA),
            Self.stop("Breizh Café", 48.8200, 2.3200, trip: Self.tripB),
        ], limit: 8)

        #expect(candidates.count == 2)
    }

    @Test("Stops from someone the member blocked never become suggestions")
    func sharedCandidatesSkipBlocked() {
        let blockedUser = UUID()
        let candidates = PlaceCandidate.fromSharedTrips([
            Self.stop("Breizh Café", by: blockedUser),
            Self.stop("Septime", 48.8530, 2.3810),
        ], blocked: [blockedUser], limit: 8)

        #expect(candidates.map(\.name) == ["Septime"])
    }

    @Test("Shared trips come before AI, then the group's interests decide")
    func rankingOrder() {
        // Three of four members like culture, one likes nightlife.
        let group = GroupInterests(memberInterests: [["culture"], ["culture"], ["culture", "nightlife"], []])

        let aiMuseum = Self.suggestion("Musée Carnavalet", 48.857, type: .museum)
        let sharedBar = Self.suggestion("La Bellevilloise", 48.869, trips: [Self.tripA], type: .nightlife)
        let sharedMuseum = Self.suggestion("Musée d'Orsay", 48.860, trips: [Self.tripA], type: .museum)
        let sharedPark = Self.suggestion("Parc des Buttes-Chaumont", 48.880, trips: [Self.tripA, Self.tripB], type: .park)

        let ranked = PlaceSuggestion.ranked(
            [aiMuseum, sharedPark, sharedBar, sharedMuseum], for: group, excluding: []
        )

        // The museum fits most of the group, so it leads the shared places
        // even though the park is in more trips. The AI museum fits just as
        // well but real travellers' picks go first.
        #expect(ranked.map(\.place.name) == [
            "Musée d'Orsay", "La Bellevilloise", "Parc des Buttes-Chaumont", "Musée Carnavalet",
        ])
    }

    @Test("With no interests to go on, the places in most trips lead")
    func rankingFallsBackToPopularity() {
        let group = GroupInterests(memberInterests: [[], []])
        let once = Self.suggestion("Septime", 48.853, trips: [Self.tripA], type: .restaurant)
        let twice = Self.suggestion("Breizh Café", 48.863, trips: [Self.tripA, Self.tripB], type: .restaurant)

        let ranked = PlaceSuggestion.ranked([once, twice], for: group, excluding: [])

        #expect(ranked.map(\.place.name) == ["Breizh Café", "Septime"])
    }

    @Test("Two suggestions that turn out to be one place become one row")
    func rankingMergesSamePlace() {
        // "Eiffel Tower summit" and "Eiffel Tower at night" both resolve to
        // the Eiffel Tower. The group should see it once, with both trips.
        let first = Self.suggestion("Eiffel Tower", 48.858, trips: [Self.tripA], type: nil)
        let second = Self.suggestion("Eiffel Tower", 48.858, trips: [Self.tripB], type: nil)

        let ranked = PlaceSuggestion.ranked(
            [first, second], for: GroupInterests(memberInterests: []), excluding: []
        )

        #expect(ranked.count == 1)
        #expect(ranked[0].tripIds == [Self.tripA, Self.tripB])
    }

    @Test("Places the group already has are not suggested again")
    func rankingDropsKnownPlaces() {
        let inPoll = PollPlace(name: "Septime", address: nil, latitude: 48.853, longitude: 2.36, category: .food)
        // A planned stop, titled the way members write them.
        let planned = PollPlace(
            name: "Dinner at Breizh Café", address: nil, latitude: 48.8631, longitude: 2.3601, category: .food
        )

        let ranked = PlaceSuggestion.ranked([
            Self.suggestion("Septime", 48.853, trips: [Self.tripA]),
            Self.suggestion("Breizh Café", 48.863, trips: [Self.tripA]),
            Self.suggestion("Chez Janou", 48.857, trips: [Self.tripA]),
        ], for: GroupInterests(memberInterests: []), excluding: [inPoll, planned])

        #expect(ranked.map(\.place.name) == ["Chez Janou"])
    }

    @Test("A planned stop the itinerary placed roughly still keeps its place off the list")
    func knownPlaceToleratesRoughCoordinates() {
        // An imported itinerary put "Dinner at Chez Gladines" about 330 m
        // from where the map has the restaurant, and it was offered again.
        let planned = PollPlace(
            name: "Dinner at Chez Gladines", address: nil, latitude: 48.8313, longitude: 2.3524, category: .food
        )
        let onTheMap = PollPlace(
            name: "Chez Gladines", address: nil, latitude: 48.8286, longitude: 2.3506, category: .food
        )
        // Another branch across town is a different dinner.
        let otherBranch = PollPlace(
            name: "Chez Gladines", address: nil, latitude: 48.8530, longitude: 2.3390, category: .food
        )

        #expect(PlaceMatch.isAlreadyKnown(onTheMap, as: planned))
        #expect(!PlaceMatch.isAlreadyKnown(otherBranch, as: planned))
    }

    @Test("A planned sight is recognised under the map's name, without hiding the hotel named after it")
    func knownPlaceAcceptsAnotherWording() {
        let louvre = PollPlace(
            name: "The Louvre", address: nil, latitude: 48.8606, longitude: 2.3376, category: .activity
        )
        let sacreCoeur = PollPlace(
            name: "Sacré-Cœur & Place du Tertre", address: nil,
            latitude: 48.8867, longitude: 2.3431, category: .activity
        )
        func place(_ name: String, _ latitude: Double, _ longitude: Double, _ category: ActivityCategory) -> PollPlace {
            PollPlace(name: name, address: nil, latitude: latitude, longitude: longitude, category: category)
        }

        #expect(PlaceMatch.isAlreadyKnown(place("Musée du Louvre", 48.8611, 2.3364, .activity), as: louvre))
        #expect(PlaceMatch.isAlreadyKnown(place("Sacré-Cœur Basilica", 48.8867, 2.3430, .activity), as: sacreCoeur))
        // Planning the museum is no reason to keep the hotel out of a poll
        // about where to stay.
        #expect(!PlaceMatch.isAlreadyKnown(place("Hôtel du Louvre", 48.8611, 2.3364, .accommodation), as: louvre))
    }

    @Test("Each suggestion says where it came from, and AI is never passed off as a traveller's pick")
    func suggestionReasons() {
        let group = GroupInterests(memberInterests: [["culture"], ["food"]])

        #expect(Self.suggestion("A", 48.85).reason(for: group) == "Suggested by AI")
        #expect(Self.suggestion("B", 48.85, trips: [Self.tripA]).reason(for: group) == "In a shared trip")
        #expect(
            Self.suggestion("C", 48.85, trips: [Self.tripA, Self.tripB], type: .museum).reason(for: group)
                == "In 2 shared trips · Culture"
        )
        // Nobody in this group chose nightlife, so a bar gets no interest tag.
        #expect(Self.suggestion("D", 48.85, type: .nightlife).reason(for: group) == "Suggested by AI")
    }

    @Test("A shared stop decodes from the nested shape the API returns")
    func sharedStopDecoding() throws {
        let json = """
        {
            "title": "Breizh Café",
            "latitude": 48.863,
            "longitude": 2.364,
            "day": { "trip": {
                "id": "11111111-1111-1111-1111-111111111111",
                "created_by": "22222222-2222-2222-2222-222222222222"
            } }
        }
        """.data(using: .utf8)!

        let stop = try JSONDecoder().decode(SharedTripStop.self, from: json)

        #expect(stop.title == "Breizh Café")
        #expect(stop.tripId == UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        #expect(stop.createdBy == UUID(uuidString: "22222222-2222-2222-2222-222222222222"))
    }

    // MARK: - Payload Encoding

    @Test("CreatePollPayload encodes with snake_case keys")
    func createPollPayloadEncoding() throws {
        let tripId = UUID()
        let userId = UUID()

        let payload = CreatePollPayload(
            tripId: tripId,
            title: "Best beach?",
            description: "Vote for your favorite",
            allowMultiple: true,
            createdBy: userId
        )

        let data = try JSONEncoder().encode(payload)
        let dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        #expect(dict["trip_id"] != nil)
        #expect(dict["title"] as? String == "Best beach?")
        #expect(dict["description"] as? String == "Vote for your favorite")
        #expect(dict["allow_multiple"] as? Bool == true)
        #expect(dict["created_by"] != nil)

        // Snake_case, not camelCase
        #expect(dict["tripId"] == nil)
        #expect(dict["allowMultiple"] == nil)
        #expect(dict["createdBy"] == nil)
    }

    @Test("CreatePollOptionPayload encodes with snake_case keys")
    func createPollOptionPayloadEncoding() throws {
        let pollId = UUID()

        let payload = CreatePollOptionPayload(pollId: pollId, title: "Option A", sortOrder: 0)

        let data = try JSONEncoder().encode(payload)
        let dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        #expect(dict["poll_id"] != nil)
        #expect(dict["title"] as? String == "Option A")
        #expect(dict["sort_order"] as? Int == 0)

        #expect(dict["pollId"] == nil)
        #expect(dict["sortOrder"] == nil)
    }

    @Test("A text poll sends no kind and no place fields, so it saves on a database without them")
    func textPollPayloadIsUnchanged() throws {
        let poll = CreatePollPayload(tripId: UUID(), title: "Dinner", description: nil,
                                     allowMultiple: false, createdBy: UUID())
        let option = CreatePollOptionPayload(pollId: UUID(), title: "Pizza", sortOrder: 0)

        let pollKeys = try Self.keys(of: poll)
        let optionKeys = try Self.keys(of: option)

        #expect(!pollKeys.contains("kind"))
        #expect(optionKeys == ["poll_id", "title", "sort_order"])
    }

    @Test("In a poll with places every option sends the same keys, or the batch insert is rejected")
    func placeOptionsShareKeys() throws {
        let pollId = UUID()
        let yes = CreatePollOptionPayload(
            pollId: pollId, title: "Yes", sortOrder: 0,
            locationName: "Time Out Market", latitude: 38.7069, longitude: -9.1459,
            category: .food, writesPlaceFields: true
        )
        let no = CreatePollOptionPayload(pollId: pollId, title: "No", sortOrder: 1, writesPlaceFields: true)

        let yesKeys = try Self.keys(of: yes)
        let noKeys = try Self.keys(of: no)
        #expect(yesKeys == noKeys)

        let data = try JSONEncoder().encode(yes)
        let dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(dict["location_name"] as? String == "Time Out Market")
        #expect(dict["category"] as? String == "food")
        #expect(dict["writesPlaceFields"] == nil)
    }

    @Test("A place poll sends its kind")
    func placePollSendsKind() throws {
        let payload = CreatePollPayload(tripId: UUID(), title: "Dinner", description: nil,
                                        allowMultiple: false, createdBy: UUID(), kind: .yesNo)
        let data = try JSONEncoder().encode(payload)
        let dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(dict["kind"] as? String == "yes_no")
    }

    private static func keys(of value: some Encodable) throws -> Set<String> {
        let data = try JSONEncoder().encode(value)
        let dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return Set(dict.keys)
    }

    @Test("CreatePollVotePayload encodes with snake_case keys")
    func createPollVotePayloadEncoding() throws {
        let payload = CreatePollVotePayload(pollId: UUID(), optionId: UUID(), userId: UUID())

        let data = try JSONEncoder().encode(payload)
        let dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        #expect(dict["poll_id"] != nil)
        #expect(dict["option_id"] != nil)
        #expect(dict["user_id"] != nil)

        #expect(dict["pollId"] == nil)
        #expect(dict["optionId"] == nil)
        #expect(dict["userId"] == nil)
    }

    @Test("ClosePollPayload encodes status and closed_at")
    func closePollPayloadEncoding() throws {
        let payload = ClosePollPayload(status: .closed, closedAt: Date())

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)
        let dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        #expect(dict["status"] as? String == "closed")
        #expect(dict["closed_at"] != nil)
        #expect(dict["closedAt"] == nil)
    }

    // MARK: - Identifiable / Sendable

    @Test("Poll conforms to Identifiable with unique IDs")
    func pollIdentifiable() {
        let poll1 = Poll(tripId: UUID(), title: "A", createdBy: UUID())
        let poll2 = Poll(tripId: UUID(), title: "B", createdBy: UUID())
        #expect(poll1.id != poll2.id)
    }

    @Test("PollOption conforms to Identifiable with unique IDs")
    func optionIdentifiable() {
        let opt1 = PollOption(pollId: UUID(), title: "A")
        let opt2 = PollOption(pollId: UUID(), title: "B")
        #expect(opt1.id != opt2.id)
    }

    @Test("PollVote conforms to Identifiable with unique IDs")
    func voteIdentifiable() {
        let v1 = PollVote(pollId: UUID(), optionId: UUID(), userId: UUID())
        let v2 = PollVote(pollId: UUID(), optionId: UUID(), userId: UUID())
        #expect(v1.id != v2.id)
    }

    // MARK: - Nested Decoding (Poll with Options and Votes)

    @Test("Decodes poll with nested options and votes")
    func decodeNestedPoll() throws {
        let json = """
        {
            "id": "11111111-1111-1111-1111-111111111111",
            "trip_id": "22222222-2222-2222-2222-222222222222",
            "title": "Where to eat?",
            "status": "open",
            "allow_multiple": false,
            "created_by": "33333333-3333-3333-3333-333333333333",
            "created_at": "2025-06-01T10:00:00+00:00",
            "updated_at": "2025-06-01T10:00:00+00:00",
            "options": [
                {
                    "id": "44444444-4444-4444-4444-444444444444",
                    "poll_id": "11111111-1111-1111-1111-111111111111",
                    "title": "Pizza",
                    "sort_order": 0,
                    "created_at": "2025-06-01T10:00:00+00:00",
                    "votes": [
                        {
                            "id": "55555555-5555-5555-5555-555555555555",
                            "poll_id": "11111111-1111-1111-1111-111111111111",
                            "option_id": "44444444-4444-4444-4444-444444444444",
                            "user_id": "66666666-6666-6666-6666-666666666666",
                            "created_at": "2025-06-01T11:00:00+00:00"
                        }
                    ]
                },
                {
                    "id": "77777777-7777-7777-7777-777777777777",
                    "poll_id": "11111111-1111-1111-1111-111111111111",
                    "title": "Sushi",
                    "sort_order": 1,
                    "created_at": "2025-06-01T10:00:00+00:00",
                    "votes": []
                }
            ]
        }
        """.data(using: .utf8)!

        let poll = try Self.supabaseDecoder.decode(Poll.self, from: json)

        #expect(poll.options?.count == 2)
        #expect(poll.totalVotes == 1)

        let sorted = poll.sortedOptions
        #expect(sorted[0].title == "Pizza")
        #expect(sorted[0].voteCount == 1)
        #expect(sorted[0].votePercentage(totalVotes: poll.totalVotes) == 1.0)
        #expect(sorted[1].title == "Sushi")
        #expect(sorted[1].voteCount == 0)
        #expect(sorted[1].votePercentage(totalVotes: poll.totalVotes) == 0.0)
    }
}
