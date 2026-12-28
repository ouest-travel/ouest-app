import SwiftUI
import Supabase

/// The first-trip steps. Each ticks itself off from what the account really
/// has, so nothing needs to be tracked separately.
///
/// Someone who has only joined a trip gets their own steps. They didn't create
/// it or invite anyone, and invites are view-only by default, so theirs are
/// things every member can do.
struct GettingStarted: Equatable {
    enum Step {
        case trip, invite, plan, cost
        case join, vote, pack, passport

        var title: String {
            switch self {
            case .trip: "Create your first trip"
            case .plan: "Add a place to a day"
            case .invite: "Invite your crew"
            case .cost: "Log a shared cost"
            case .join: "Join the trip"
            case .vote: "Vote in a poll"
            case .pack: "Add something to the packing list"
            case .passport: "Add your passport country"
            }
        }
    }

    let title: String
    let steps: [Step]
    var done: Set<Step> = []
    /// The trip the steps open.
    var tripId: UUID?

    /// Steps for someone planning their own trip.
    init(tripCount: Int, hasActivity: Bool, largestCrew: Int, hasExpense: Bool) {
        title = "Your first trip"
        steps = [.trip, .invite, .plan, .cost]
        if tripCount > 0 { done.insert(.trip) }
        if hasActivity { done.insert(.plan) }
        if largestCrew > 1 { done.insert(.invite) }
        if hasExpense { done.insert(.cost) }
    }

    /// Steps for someone who joined a friend's trip. Voting is listed only
    /// while there is a poll to vote in, or once they have voted.
    init(joinedTrip: String, hasOpenPoll: Bool, hasVoted: Bool, hasPacked: Bool, hasPassport: Bool) {
        title = "Get ready for \(joinedTrip)"
        steps = hasOpenPoll || hasVoted ? [.join, .vote, .pack, .passport] : [.join, .pack, .passport]
        done = [.join]
        if hasVoted { done.insert(.vote) }
        if hasPacked { done.insert(.pack) }
        if hasPassport { done.insert(.passport) }
    }

    var isComplete: Bool { done.count == steps.count }

    /// Every step of planning a trip after the first needs a trip to exist.
    func isAvailable(_ step: Step) -> Bool {
        switch step {
        case .invite, .plan, .cost: done.contains(.trip)
        case .trip, .join, .vote, .pack, .passport: true
        }
    }

    /// `trips` in the order they matter to the user; the first is the one the steps open.
    static func load(trips: [Trip], members: [UUID: [TripMemberPreview]], hasPassport: Bool) async -> GettingStarted? {
        struct Row: Decodable { let id: UUID }
        // Without this, everyone would look like a guest on their own trips.
        guard let userId = try? await SupabaseManager.client.auth.session.user.id else { return nil }

        func hasOwnRow(in table: String, owner: String, tripId: UUID? = nil) async -> Bool {
            var query = SupabaseManager.client
                .from(table)
                .select("id")
                .eq(owner, value: userId)
            if let tripId { query = query.eq("trip_id", value: tripId) }
            let rows: [Row]? = try? await query.limit(1).execute().value
            return rows?.isEmpty == false
        }

        let ownTrips = trips.filter { $0.createdBy == userId }

        if ownTrips.isEmpty, let trip = trips.first(where: { $0.status != .completed }) {
            let polls = (try? await PollService.fetchPolls(tripId: trip.id)) ?? []
            var progress = GettingStarted(
                joinedTrip: trip.title,
                hasOpenPoll: polls.contains(where: \.isOpen),
                hasVoted: polls.contains { $0.sortedOptions.contains { $0.hasVote(by: userId) } },
                hasPacked: await hasOwnRow(in: "packing_items", owner: "created_by", tripId: trip.id),
                hasPassport: hasPassport
            )
            progress.tripId = trip.id
            return progress
        }

        var progress = GettingStarted(
            tripCount: ownTrips.count,
            hasActivity: await hasOwnRow(in: "activities", owner: "created_by"),
            largestCrew: ownTrips.compactMap { members[$0.id]?.count }.max() ?? 0,
            hasExpense: await hasOwnRow(in: "expenses", owner: "paid_by")
        )
        progress.tripId = ownTrips.first?.id
        return progress
    }
}

struct GettingStartedCard: View {
    let progress: GettingStarted
    var onSelect: (GettingStarted.Step) -> Void
    var onDismiss: () -> Void

    var body: some View {
        OuestCard {
            VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
                HStack {
                    VStack(alignment: .leading, spacing: OuestTheme.Spacing.xxs) {
                        Text(progress.title)
                            .font(OuestTheme.Typography.sectionTitle)
                        Text("\(progress.done.count) of \(progress.steps.count) done")
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                    }
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Hide these steps")
                }

                ForEach(progress.steps, id: \.self) { step in
                    let isDone = progress.done.contains(step)
                    Button { onSelect(step) } label: {
                        HStack(spacing: OuestTheme.Spacing.md) {
                            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isDone ? OuestTheme.Colors.success : OuestTheme.Colors.textSecondary)
                            Text(step.title)
                                .font(OuestTheme.Typography.body)
                                .strikethrough(isDone)
                                .foregroundStyle(OuestTheme.Colors.textPrimary)
                            Spacer()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isDone || !progress.isAvailable(step))
                    .opacity(progress.isAvailable(step) ? 1 : 0.5)
                    .accessibilityValue(isDone ? "Done" : "Not done")
                }
            }
        }
    }
}
