import Foundation
import Observation

/// Manages expenses for a single trip (CRUD, splits, balances)
@MainActor @Observable
final class ExpensesViewModel {

    // MARK: - State

    var expenses: [Expense] = []
    var members: [TripMember] = []
    var isLoading = false
    var isSaving = false

    // MARK: - Error surface
    //
    // Design brief §View-model change: the view model exposes a typed
    // OuestError plus the raw string, not `errorMessage: String?`. Views
    // read `failure` for the taxonomy (title, symbol, recovery action)
    // and `failureDetail` for the debug disclosure. Keeps someone from
    // stuffing a raw Postgres message into the view layer.
    var failure: OuestError?
    var failureDetail: String?
    /// Marking or undoing a payment failed. Separate from `failure`, which
    /// replaces the expenses screen behind the Balances sheet.
    var settleError: String?

    // MARK: - Navigation State

    var showAddExpense = false
    var showBalanceSummary = false
    var editingExpense: Expense?

    // MARK: - Form Fields

    var expenseTitle = ""
    var expenseDescription = ""
    var expenseAmountText = ""
    var expenseCategory: ExpenseCategory = .other
    var expenseDate = Date()
    var splitType: SplitType = .equal
    var selectedMembers: Set<UUID> = []
    var customSplits: [UUID: String] = [:]
    var receiptImageData: Data?

    /// Currency the user is entering this expense in. Defaults to the trip's
    /// currency; the picker can swap it to anything in `CommonCurrency.all`.
    /// On edit, this reflects the original currency the expense was paid in
    /// and the picker is locked so the frozen FX rate stays consistent.
    var expenseCurrency: String = "USD"

    /// Live FX rate fetched when `expenseCurrency != trip.currency`. Nil when
    /// no conversion is needed (same currency). Frozen into the row on save.
    var liveFXRate: Double?
    var isFetchingFXRate = false
    var fxFetchError: String?

    // MARK: - Trip Reference

    let trip: Trip
    private var currentUserId: UUID?

    init(trip: Trip) {
        self.trip = trip
        self.expenseCurrency = trip.currency ?? "USD"
    }

    // MARK: - Computed

    var isFormValid: Bool {
        let trimmed = expenseTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let amount = Double(expenseAmountText), amount > 0 else { return false }
        if splitType != .full && selectedMembers.isEmpty { return false }
        // If a foreign currency is picked we need the FX rate to be available
        // before save; otherwise we can't compute the trip-currency amount.
        if needsCurrencyConversion && liveFXRate == nil { return false }
        return true
    }

    /// True when the user picked a currency different from the trip's, which
    /// means a conversion (and live FX rate) is required at save time.
    var needsCurrencyConversion: Bool {
        let trip = (trip.currency ?? "USD").uppercased()
        return expenseCurrency.uppercased() != trip
    }

    /// Trip-currency equivalent of `expenseAmountText`, using the live rate.
    /// Returns nil when no conversion is needed or the rate hasn't loaded.
    var convertedAmountPreview: Double? {
        guard needsCurrencyConversion, let rate = liveFXRate else { return nil }
        guard let amount = Double(expenseAmountText), amount > 0 else { return nil }
        return amount * rate
    }

    /// "≈ $68.00 CAD" — preview string for the converted amount.
    var convertedAmountPreviewText: String? {
        guard let converted = convertedAmountPreview else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = trip.currency ?? "USD"
        guard let formatted = formatter.string(from: NSNumber(value: converted)) else { return nil }
        return "≈ \(formatted)"
    }

    /// True iff the currency picker should be enabled. Locked in edit mode so
    /// the frozen FX rate stays coherent with the stored splits.
    var canEditCurrency: Bool { editingExpense == nil }

    var totalSpent: Double {
        expenses.reduce(0) { $0 + $1.amount }
    }

    var budgetRemaining: Double? {
        guard let budget = trip.budget, budget > 0 else { return nil }
        return budget - totalSpent
    }

    /// Fraction of budget spent (0...1+), nil if no budget
    var budgetProgress: Double? {
        guard let budget = trip.budget, budget > 0 else { return nil }
        return totalSpent / budget
    }

    var formattedTotalSpent: String {
        formatCurrency(totalSpent)
    }

    // MARK: - Balance Computation

    private var tripCurrency: String { trip.currency ?? "USD" }

    /// Net balance per member across all expenses.
    ///
    /// Whatever isn't shared out is the payer's own cost: a "Full Amount"
    /// expense, or the cent left over when 100 is split three ways. So balances
    /// always add up to zero, and nobody is shown as owed money that no one owes.
    ///
    /// A settled split represents a reimbursement that's already happened
    /// (debtor paid the payer back outside the app). We cancel it from
    /// BOTH sides, so it stops affecting either person's net balance.
    var memberBalances: [MemberBalance] {
        var paid: [UUID: Double] = [:]
        var owed: [UUID: Double] = [:]

        for expense in expenses {
            let splits = expense.splits ?? []
            let shared = splits.reduce(0) { $0 + $1.amount }
            paid[expense.paidBy, default: 0] += expense.amount
            owed[expense.paidBy, default: 0] += expense.amount - shared

            for split in splits {
                // The payer's split for their own expense doesn't count as a
                // reimbursement — they "settled" with themselves.
                if split.isSettled && split.userId != expense.paidBy {
                    paid[expense.paidBy, default: 0] -= split.amount
                } else {
                    owed[split.userId, default: 0] += split.amount
                }
            }
        }

        // Build balances for all unique user IDs
        let allUserIds = Set(paid.keys).union(owed.keys)
        return allUserIds.map { userId in
            let profile = profile(for: userId)
            return MemberBalance(
                userId: userId,
                name: profile?.fullName ?? "Unknown",
                avatarUrl: profile?.avatarUrl,
                totalPaid: paid[userId, default: 0],
                totalOwed: owed[userId, default: 0],
                currencyCode: tripCurrency
            )
        }
        .sorted { $0.netBalance > $1.netBalance }
    }

    /// Who someone is, including people who left the trip: they're gone from
    /// `members`, but their expenses and splits still carry their profile.
    private func profile(for userId: UUID) -> Profile? {
        if let member = members.first(where: { $0.userId == userId }) { return member.profile }
        for expense in expenses {
            if expense.paidBy == userId, let profile = expense.paidByProfile { return profile }
            if let profile = expense.splits?.first(where: { $0.userId == userId })?.profile { return profile }
        }
        return nil
    }

    /// Two people, whichever way round.
    private struct Pair: Hashable {
        let first: UUID
        let second: UUID

        init(_ a: UUID, _ b: UUID) {
            (first, second) = a.uuidString < b.uuidString ? (a, b) : (b, a)
        }
    }

    /// Splits where someone owes, or has paid back, the person who paid.
    private func splitsByPair(settled: Bool) -> [Pair: [(payer: UUID, split: ExpenseSplit)]] {
        var groups: [Pair: [(payer: UUID, split: ExpenseSplit)]] = [:]
        for expense in expenses {
            for split in expense.splits ?? []
            where split.isSettled == settled && split.userId != expense.paidBy {
                groups[Pair(split.userId, expense.paidBy), default: []].append((expense.paidBy, split))
            }
        }
        return groups
    }

    /// Who owes whom after netting off both directions, and how much.
    private func net(_ pair: Pair, _ entries: [(payer: UUID, split: ExpenseSplit)]) -> (from: UUID, to: UUID, amount: Double) {
        let firstOwes = entries.reduce(0) {
            $0 + ($1.payer == pair.second ? $1.split.amount : -$1.split.amount)
        }
        return firstOwes >= 0
            ? (pair.first, pair.second, firstOwes)
            : (pair.second, pair.first, -firstOwes)
    }

    /// What each pair of people owe each other, as one payment.
    ///
    /// Debts stay between the two people who shared the expense, rather than
    /// being passed along to someone else to save a payment. That is what lets
    /// Mark Paid settle exactly the amount shown.
    var settlements: [Settlement] {
        let balances = Dictionary(uniqueKeysWithValues: memberBalances.map { ($0.userId, $0) })
        return splitsByPair(settled: false).compactMap { pair, entries -> Settlement? in
            let debt = net(pair, entries)
            guard debt.amount > 0.005, let from = balances[debt.from], let to = balances[debt.to] else { return nil }
            return Settlement(from: from, to: to, amount: debt.amount)
        }
        .sorted { ($1.amount, $0.id) < ($0.amount, $1.id) }
    }

    // MARK: - Load

    func loadExpenses() async {
        isLoading = expenses.isEmpty
        failure = nil

        failureDetail = nil

        do {
            currentUserId = try await SupabaseManager.client.auth.session.user.id
            async let fetchedExpenses = ExpensesService.fetchExpenses(tripId: trip.id)
            async let fetchedMembers = TripService.fetchMembers(tripId: trip.id)
            expenses = try await fetchedExpenses
            members = try await fetchedMembers
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
        }

        isLoading = false
    }

    // MARK: - Save Expense

    func saveExpense() async -> Bool {
        guard let userId = currentUserId else { return false }
        guard let amountInput = Double(expenseAmountText), amountInput > 0 else { return false }
        isSaving = true

        let trimmedTitle = expenseTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        // Resolve trip-currency amount + frozen FX fields up front. For
        // same-currency expenses these stay nil; for foreign-currency
        // expenses we lock today's rate (or the previously-frozen one when
        // editing) before any DB writes.
        let convertedAmount: Double
        let originalAmountForRow: Double?
        let originalCurrencyForRow: String?
        let fxRateForRow: Double?

        if needsCurrencyConversion {
            // Pull a rate now. In edit mode `liveFXRate` is the locked rate
            // from the original row; in create mode it should already have
            // been fetched by the picker, but re-fetch defensively if missing.
            var rate = liveFXRate
            if rate == nil {
                await refreshFXRate()
                rate = liveFXRate
            }
            guard let rate, rate > 0 else {
                fxFetchError = fxFetchError ?? "Couldn't fetch an exchange rate. Try again."
                HapticFeedback.error()
                isSaving = false
                return false
            }
            convertedAmount = amountInput * rate
            originalAmountForRow = amountInput
            originalCurrencyForRow = expenseCurrency.uppercased()
            fxRateForRow = rate
        } else {
            convertedAmount = amountInput
            originalAmountForRow = nil
            originalCurrencyForRow = nil
            fxRateForRow = nil
        }

        do {
            if let editing = editingExpense {
                // Upload receipt if provided
                var receiptUrl = editing.receiptUrl
                if let imageData = receiptImageData {
                    receiptUrl = try await StorageService.uploadReceipt(
                        data: imageData, tripId: trip.id, expenseId: editing.id
                    )
                }

                // Update existing expense
                let payload = UpdateExpensePayload(
                    title: trimmedTitle,
                    description: expenseDescription.isEmpty ? nil : expenseDescription,
                    amount: convertedAmount,
                    currency: tripCurrency,
                    originalAmount: originalAmountForRow,
                    originalCurrency: originalCurrencyForRow,
                    fxRate: fxRateForRow,
                    category: expenseCategory,
                    date: expenseDate,
                    splitType: splitType,
                    receiptUrl: receiptUrl,
                    nullFields: expenseDescription.isEmpty ? [.description] : []
                )
                let updated = try await ExpensesService.updateExpense(id: editing.id, payload)

                let changes = splitChanges(
                    editing: editing, totalAmount: convertedAmount, fxRate: fxRateForRow
                )
                try await ExpensesService.saveSplits(changes.save)
                try await ExpensesService.deleteSplits(expenseId: editing.id, userIds: changes.remove)

                // It's saved by now, so a failed refresh isn't a failed save.
                if let fresh = try? await ExpensesService.fetchExpenses(tripId: trip.id) {
                    expenses = fresh
                } else if let index = expenses.firstIndex(where: { $0.id == editing.id }) {
                    expenses[index] = updated
                }
            } else {
                // Create new expense (no receipt yet — upload after we have the ID)
                let payload = CreateExpensePayload(
                    tripId: trip.id,
                    paidBy: userId,
                    title: trimmedTitle,
                    description: expenseDescription.isEmpty ? nil : expenseDescription,
                    amount: convertedAmount,
                    currency: tripCurrency,
                    originalAmount: originalAmountForRow,
                    originalCurrency: originalCurrencyForRow,
                    fxRate: fxRateForRow,
                    category: expenseCategory,
                    date: expenseDate,
                    splitType: splitType,
                    receiptUrl: nil
                )
                let created = try await ExpensesService.createExpense(payload)

                // Upload receipt if provided
                if let imageData = receiptImageData {
                    let receiptUrl = try await StorageService.uploadReceipt(
                        data: imageData, tripId: trip.id, expenseId: created.id
                    )
                    _ = try await ExpensesService.updateExpense(
                        id: created.id,
                        UpdateExpensePayload(receiptUrl: receiptUrl)
                    )
                }

                // Create splits
                let splitPayloads = buildSplitPayloads(
                    expenseId: created.id,
                    totalAmount: convertedAmount,
                    fxRate: fxRateForRow
                )
                try await ExpensesService.createSplits(splitPayloads)

                // Re-fetch to get nested split/profile data
                let fullExpenses = try await ExpensesService.fetchExpenses(tripId: trip.id)
                expenses = fullExpenses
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

    // MARK: - Delete Expense

    func deleteExpense(_ expense: Expense) async {
        do {
            try await ExpensesService.deleteExpense(id: expense.id)
            expenses.removeAll { $0.id == expense.id }
            HapticFeedback.success()
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
            HapticFeedback.error()
        }
    }

    // MARK: - Settle / Unsettle

    /// Everything already settled, one row per pair of people, so the Balances
    /// view can render "Tim paid Dev · $95 · Undo". Sorted latest-first.
    var settledGroups: [SettledGroup] {
        splitsByPair(settled: true).map { pair, entries in
            let payment = net(pair, entries)
            let debtor = profile(for: payment.from)
            let payer = profile(for: payment.to)
            return SettledGroup(
                debtorId: payment.from,
                debtorName: debtor?.fullName ?? "Unknown",
                debtorAvatarUrl: debtor?.avatarUrl,
                payerId: payment.to,
                payerName: payer?.fullName ?? "Unknown",
                payerAvatarUrl: payer?.avatarUrl,
                amount: payment.amount,
                splitIds: entries.map { $0.split.id },
                latestSettledAt: entries.compactMap { $0.split.settledAt }.max()
            )
        }
        .sorted { ($0.latestSettledAt ?? .distantPast) > ($1.latestSettledAt ?? .distantPast) }
    }

    /// Everything still unpaid between the two people, in both directions.
    /// Settling only one direction would leave the other one owed.
    func splitIds(for settlement: Settlement) -> [UUID] {
        let pair = Pair(settlement.from.userId, settlement.to.userId)
        return (splitsByPair(settled: false)[pair] ?? []).map { $0.split.id }
    }

    /// Mark a suggested settlement as paid.
    func markSettlementPaid(_ settlement: Settlement) async {
        await setSettled(splitIds(for: settlement), true)
    }

    /// Reverse a settled group. Symmetric to markSettlementPaid.
    func unsettleGroup(_ group: SettledGroup) async {
        await setSettled(group.splitIds, false)
    }

    private func setSettled(_ ids: [UUID], _ isSettled: Bool) async {
        guard !ids.isEmpty else { return }
        HapticFeedback.medium()
        do {
            try await ExpensesService.setSplitsSettled(ids: ids, isSettled)
            updateSplitsLocally(Set(ids), settled: isSettled)
            HapticFeedback.success()
        } catch {
            settleError = error.localizedDescription
            HapticFeedback.error()
            // Show what was really saved.
            if let fresh = try? await ExpensesService.fetchExpenses(tripId: trip.id) {
                expenses = fresh
            }
        }
    }

    // MARK: - Import Estimates from Itinerary

    /// Import estimated costs from itinerary activities as expenses.
    /// Only imports activities with costEstimate > 0. Skips duplicates by title,
    /// and anything in a currency we can't get a rate for.
    func importEstimatesFromItinerary() async -> (imported: Int, skipped: Int) {
        guard let userId = currentUserId else { return (0, 0) }
        isSaving = true
        failure = nil

        failureDetail = nil

        do {
            let days = try await ItineraryService.fetchDays(tripId: trip.id)
            var importedCount = 0
            var skippedCount = 0

            let activitiesWithCosts = days.flatMap { day in
                (day.activities ?? []).filter { ($0.costEstimate ?? 0) > 0 }
            }

            let existingTitles = Set(expenses.map(\.title))

            for activity in activitiesWithCosts {
                guard !existingTitles.contains(activity.title) else { continue }

                let from = activity.currency ?? tripCurrency
                guard let rate = try? await CurrencyService.fetchRate(from: from, to: tripCurrency),
                      let payload = estimatePayload(for: activity, paidBy: userId, rate: rate) else {
                    skippedCount += 1
                    continue
                }

                _ = try await ExpensesService.createExpense(payload)
                importedCount += 1
            }

            if importedCount > 0 {
                expenses = try await ExpensesService.fetchExpenses(tripId: trip.id)
                HapticFeedback.success()
            }

            isSaving = false
            return (importedCount, skippedCount)
        } catch {
            failure = OuestError(error)

            failureDetail = error.localizedDescription
            HapticFeedback.error()
            isSaving = false
            return (0, 0)
        }
    }

    /// An itinerary estimate as an expense in the trip's currency. `rate` is the
    /// value of one unit of the activity's currency. Nil when there's no cost
    /// left to record after rounding.
    func estimatePayload(for activity: Activity, paidBy: UUID, rate: Double) -> CreateExpensePayload? {
        guard let cost = activity.costEstimate else { return nil }
        let amount = (cost * rate * 100).rounded() / 100
        guard amount > 0 else { return nil }

        let category: ExpenseCategory = switch activity.category {
        case .food: .food
        case .transport: .transport
        case .accommodation: .accommodation
        case .activity: .activity
        case .other: .other
        }
        let original = (activity.currency ?? tripCurrency).uppercased()
        let isForeign = original != tripCurrency.uppercased()

        return CreateExpensePayload(
            tripId: trip.id,
            paidBy: paidBy,
            title: activity.title,
            description: "Estimated from itinerary",
            amount: amount,
            currency: tripCurrency,
            originalAmount: isForeign ? cost : nil,
            originalCurrency: isForeign ? original : nil,
            fxRate: isForeign ? rate : nil,
            category: category,
            date: nil,
            splitType: .full,
            receiptUrl: nil
        )
    }

    // MARK: - Form Lifecycle

    func resetForm() {
        expenseTitle = ""
        expenseDescription = ""
        expenseAmountText = ""
        expenseCategory = .other
        expenseDate = Date()
        splitType = .equal
        selectedMembers = []
        customSplits = [:]
        receiptImageData = nil
        editingExpense = nil
        expenseCurrency = trip.currency ?? "USD"
        liveFXRate = nil
        isFetchingFXRate = false
        fxFetchError = nil
    }

    func populateFormFromExpense(_ expense: Expense) {
        editingExpense = expense
        expenseTitle = expense.title
        expenseDescription = expense.description ?? ""
        expenseCategory = expense.category
        expenseDate = expense.date ?? Date()
        splitType = expense.splitType

        // For foreign-currency expenses, populate amount + splits in the
        // ORIGINAL currency the payer entered. The frozen FX rate stays
        // locked so we can re-convert on save without re-quoting.
        if let originalAmount = expense.originalAmount,
           let originalCurrency = expense.originalCurrency,
           let fxRate = expense.fxRate {
            expenseAmountText = String(format: "%.2f", originalAmount)
            expenseCurrency = originalCurrency
            liveFXRate = fxRate
        } else {
            expenseAmountText = String(format: "%.2f", expense.amount)
            expenseCurrency = expense.currency ?? trip.currency ?? "USD"
            liveFXRate = nil
        }

        // Populate selected members from existing splits. Reverse-convert
        // split amounts to the original currency when applicable.
        if let splits = expense.splits {
            selectedMembers = Set(splits.map(\.userId))
            for split in splits {
                customSplits[split.userId] = splitText(split, fxRate: liveFXRate)
            }
        }
    }

    // MARK: - FX

    /// Fetch the rate to convert from `expenseCurrency` to the trip's
    /// currency. Clears the rate when no conversion is needed. Call this from
    /// the view whenever the currency picker changes.
    func refreshFXRate() async {
        // Edit mode keeps the frozen rate — never re-quote. An expense imported
        // before rates were stored has none, and can't be saved without one.
        if !canEditCurrency && liveFXRate != nil { return }
        guard needsCurrencyConversion else {
            liveFXRate = nil
            fxFetchError = nil
            return
        }
        let from = expenseCurrency
        let to = trip.currency ?? "USD"
        isFetchingFXRate = true
        fxFetchError = nil
        do {
            let rate = try await CurrencyService.fetchRate(from: from, to: to)
            // Only apply if the picker hasn't changed mid-flight.
            if expenseCurrency == from {
                liveFXRate = rate
            }
        } catch {
            liveFXRate = nil
            fxFetchError = error.localizedDescription
        }
        isFetchingFXRate = false
    }

    /// Pre-select all members for a new expense
    func preselectAllMembers() {
        selectedMembers = Set(members.map(\.userId))
    }

    // MARK: - Private Helpers

    /// Build split rows in the trip's currency. `totalAmount` is already
    /// converted to trip currency by the caller; for `.custom` splits the
    /// per-person entries are still in `expenseCurrency`, so we apply
    /// `fxRate` (when set) to convert each one.
    private func buildSplitPayloads(
        expenseId: UUID,
        totalAmount: Double,
        fxRate: Double?
    ) -> [CreateSplitPayload] {
        switch splitType {
        case .full:
            // No splits needed for full-amount expenses
            return []
        case .equal:
            let memberIds = Array(selectedMembers)
            guard !memberIds.isEmpty else { return [] }
            let perPerson = totalAmount / Double(memberIds.count)
            return memberIds.map {
                CreateSplitPayload(expenseId: expenseId, userId: $0, amount: perPerson)
            }
        case .custom:
            return selectedMembers.compactMap { userId in
                guard let amountStr = customSplits[userId],
                      let amount = Double(amountStr), amount > 0 else { return nil }
                let converted = (fxRate ?? 1.0) * amount
                return CreateSplitPayload(expenseId: expenseId, userId: userId, amount: converted)
            }
        }
    }

    /// Which splits an edit really changes. Shares that stay the same are left
    /// alone, so renaming an expense doesn't undo who has paid.
    func splitChanges(
        editing: Expense, totalAmount: Double, fxRate: Double?
    ) -> (save: [CreateSplitPayload], remove: [UUID]) {
        let current = editing.splits ?? []
        var wanted = buildSplitPayloads(expenseId: editing.id, totalAmount: totalAmount, fxRate: fxRate)

        // A share entered in another currency is rounded when it's converted
        // back for the form, so it can come out a few cents off untouched.
        if splitType == .custom, fxRate == editing.fxRate {
            wanted = wanted.map { split in
                guard let old = current.first(where: { $0.userId == split.userId }),
                      customSplits[split.userId] == splitText(old, fxRate: editing.fxRate) else { return split }
                return CreateSplitPayload(expenseId: split.expenseId, userId: split.userId, amount: old.amount)
            }
        }

        let save = wanted.filter { split in
            !current.contains { $0.userId == split.userId && abs($0.amount - split.amount) < 0.006 }
        }
        let wantedIds = Set(wanted.map(\.userId))
        return (save, current.map(\.userId).filter { !wantedIds.contains($0) })
    }

    /// A split as shown in the form, in the currency the expense was entered in.
    private func splitText(_ split: ExpenseSplit, fxRate: Double?) -> String {
        String(format: "%.2f", split.amount / (fxRate ?? 1))
    }

    private func updateSplitsLocally(_ ids: Set<UUID>, settled: Bool) {
        for (ei, expense) in expenses.enumerated() {
            for (si, split) in (expense.splits ?? []).enumerated() where ids.contains(split.id) {
                expenses[ei].splits?[si].isSettled = settled
                expenses[ei].splits?[si].settledAt = settled ? Date() : nil
            }
        }
    }

    private func formatCurrency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = trip.currency ?? "USD"
        return formatter.string(from: NSNumber(value: value)) ?? "$\(value)"
    }
}
