import Foundation
import Supabase

/// Handles all expense-related Supabase operations
enum ExpensesService {

    /// Nested select for expenses with splits and payer profile
    private static let expenseSelect = "*, splits:expense_splits(*, profile:profiles!expense_splits_user_id_fkey(*)), paid_by_profile:profiles!expenses_paid_by_fkey(*)"

    // MARK: - Expenses

    /// Fetch all expenses for a trip, with nested splits and payer profile
    static func fetchExpenses(tripId: UUID) async throws -> [Expense] {
        try await SupabaseManager.client
            .from("expenses")
            .select(expenseSelect)
            .eq("trip_id", value: tripId)
            .order("date", ascending: false)
            .execute()
            .value
    }

    /// Create a new expense
    static func createExpense(_ payload: CreateExpensePayload) async throws -> Expense {
        try await SupabaseManager.client
            .from("expenses")
            .insert(payload)
            .select(expenseSelect)
            .single()
            .execute()
            .value
    }

    /// Update an existing expense
    static func updateExpense(id: UUID, _ payload: UpdateExpensePayload) async throws -> Expense {
        try await SupabaseManager.client
            .from("expenses")
            .update(payload)
            .eq("id", value: id)
            .select(expenseSelect)
            .single()
            .execute()
            .value
    }

    /// Delete an expense (cascades to splits)
    static func deleteExpense(id: UUID) async throws {
        try await SupabaseManager.client
            .from("expenses")
            .delete()
            .eq("id", value: id)
            .execute()
    }

    // MARK: - Splits

    /// Batch-create splits for an expense
    static func createSplits(_ payloads: [CreateSplitPayload]) async throws {
        guard !payloads.isEmpty else { return }
        try await SupabaseManager.client
            .from("expense_splits")
            .insert(payloads)
            .execute()
    }

    /// Add people to an expense, or change their share. A changed share goes
    /// back to unpaid, because what was paid no longer matches it. One request,
    /// so either every share changes or none do.
    static func saveSplits(_ payloads: [CreateSplitPayload]) async throws {
        guard !payloads.isEmpty else { return }
        try await SupabaseManager.client
            .from("expense_splits")
            .upsert(payloads.map(UnpaidSplitPayload.init), onConflict: "expense_id,user_id")
            .execute()
    }

    /// Take people off an expense
    static func deleteSplits(expenseId: UUID, userIds: [UUID]) async throws {
        guard !userIds.isEmpty else { return }
        try await SupabaseManager.client
            .from("expense_splits")
            .delete()
            .eq("expense_id", value: expenseId)
            .in("user_id", values: userIds)
            .execute()
    }

    /// Mark splits as paid or unpaid, all in one request
    static func setSplitsSettled(ids: [UUID], _ isSettled: Bool) async throws {
        struct UpdatedRow: Decodable { let id: UUID }

        // Row-level security skips rows a viewer can't change instead of
        // raising an error, so ask for the rows to know they really changed.
        let updated: [UpdatedRow] = try await SupabaseManager.client
            .from("expense_splits")
            .update(SettleSplitPayload(isSettled: isSettled, settledAt: isSettled ? Date() : nil))
            .in("id", values: ids)
            .select("id")
            .execute()
            .value
        guard updated.count == ids.count else { throw ExpensesServiceError.splitsNotUpdated }
    }
}

enum ExpensesServiceError: LocalizedError {
    /// Some splits weren't changed: no permission, or someone removed them.
    case splitsNotUpdated

    var errorDescription: String? {
        switch self {
        case .splitsNotUpdated:
            return "Nothing was marked. Only the trip's owner and editors can do this."
        }
    }
}

// MARK: - Internal Payloads

private struct SettleSplitPayload: Encodable {
    let isSettled: Bool
    let settledAt: Date?

    enum CodingKeys: String, CodingKey {
        case isSettled = "is_settled"
        case settledAt = "settled_at"
    }

    // An explicit null, so undoing a payment also clears its date.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isSettled, forKey: .isSettled)
        try container.encode(settledAt, forKey: .settledAt)
    }
}

private struct UnpaidSplitPayload: Encodable {
    let split: CreateSplitPayload

    init(_ split: CreateSplitPayload) { self.split = split }

    enum CodingKeys: String, CodingKey {
        case amount
        case expenseId = "expense_id"
        case userId = "user_id"
        case isSettled = "is_settled"
        case settledAt = "settled_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(split.expenseId, forKey: .expenseId)
        try container.encode(split.userId, forKey: .userId)
        try container.encode(split.amount, forKey: .amount)
        try container.encode(false, forKey: .isSettled)
        try container.encodeNil(forKey: .settledAt)
    }
}
