import Testing
import Foundation
@testable import Ouest

@Suite("ExpensesViewModel")
struct ExpensesViewModelTests {

    private func makeTrip(budget: Double? = nil, currency: String? = nil) -> Trip {
        Trip(
            id: UUID(),
            createdBy: UUID(),
            title: "Test Trip",
            destination: "Barcelona, Spain",
            startDate: Date(),
            endDate: Date().addingTimeInterval(7 * 86400),
            status: .planning,
            isPublic: false,
            budget: budget,
            currency: currency,
            createdAt: Date(),
            updatedAt: Date()
        )
    }

    private func makeMember(userId: UUID, name: String = "Test User") -> TripMember {
        // We can't easily create TripMember without decoder, so we'll test ViewModel logic
        // that doesn't depend on members directly
        fatalError("Use ViewModel methods that don't require TripMember creation")
    }

    @Test("Initial state is empty and not loading")
    @MainActor
    func initialState() {
        let vm = ExpensesViewModel(trip: makeTrip())
        #expect(vm.expenses.isEmpty)
        #expect(vm.members.isEmpty)
        #expect(vm.isLoading == false)
        #expect(vm.isSaving == false)
        #expect(vm.failure == nil)
        #expect(vm.failureDetail == nil)
        #expect(vm.editingExpense == nil)
        #expect(vm.showAddExpense == false)
        #expect(vm.showBalanceSummary == false)
    }

    @Test("resetForm clears all form fields")
    @MainActor
    func resetForm() {
        let vm = ExpensesViewModel(trip: makeTrip())
        // Set some values
        vm.expenseTitle = "Test"
        vm.expenseDescription = "Desc"
        vm.expenseAmountText = "50"
        vm.expenseCategory = .food
        vm.splitType = .custom
        vm.selectedMembers = [UUID(), UUID()]
        vm.customSplits = [UUID(): "25"]
        vm.editingExpense = Expense(tripId: UUID(), paidBy: UUID(), title: "Edit", amount: 10)

        vm.resetForm()

        #expect(vm.expenseTitle == "")
        #expect(vm.expenseDescription == "")
        #expect(vm.expenseAmountText == "")
        #expect(vm.expenseCategory == .other)
        #expect(vm.splitType == .equal)
        #expect(vm.selectedMembers.isEmpty)
        #expect(vm.customSplits.isEmpty)
        #expect(vm.editingExpense == nil)
    }

    @Test("isFormValid requires non-empty title and valid amount")
    @MainActor
    func formValidation() {
        let vm = ExpensesViewModel(trip: makeTrip())
        vm.selectedMembers = [UUID()]

        #expect(vm.isFormValid == false) // empty title, empty amount

        vm.expenseTitle = "Dinner"
        #expect(vm.isFormValid == false) // no amount

        vm.expenseAmountText = "0"
        #expect(vm.isFormValid == false) // zero amount

        vm.expenseAmountText = "-5"
        #expect(vm.isFormValid == false) // negative amount

        vm.expenseAmountText = "25.50"
        #expect(vm.isFormValid == true) // valid

        vm.expenseTitle = "   "
        #expect(vm.isFormValid == false) // whitespace-only title
    }

    @Test("isFormValid requires selected members for non-full splits")
    @MainActor
    func formValidationMembers() {
        let vm = ExpensesViewModel(trip: makeTrip())
        vm.expenseTitle = "Dinner"
        vm.expenseAmountText = "25"

        // Equal split with no members selected
        vm.splitType = .equal
        vm.selectedMembers = []
        #expect(vm.isFormValid == false)

        vm.selectedMembers = [UUID()]
        #expect(vm.isFormValid == true)

        // Full split doesn't need members
        vm.splitType = .full
        vm.selectedMembers = []
        #expect(vm.isFormValid == true)
    }

    @Test("totalSpent sums all expense amounts")
    @MainActor
    func totalSpent() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let tripId = UUID()
        let userId = UUID()
        vm.expenses = [
            Expense(tripId: tripId, paidBy: userId, title: "A", amount: 25),
            Expense(tripId: tripId, paidBy: userId, title: "B", amount: 30.50),
            Expense(tripId: tripId, paidBy: userId, title: "C", amount: 44.50),
        ]
        #expect(vm.totalSpent == 100.0)
    }

    @Test("budgetRemaining returns nil when no budget")
    @MainActor
    func budgetRemainingNoBudget() {
        let vm = ExpensesViewModel(trip: makeTrip())
        #expect(vm.budgetRemaining == nil)
        #expect(vm.budgetProgress == nil)
    }

    @Test("budgetRemaining computes correctly with budget")
    @MainActor
    func budgetRemainingWithBudget() {
        let vm = ExpensesViewModel(trip: makeTrip(budget: 1000, currency: "USD"))
        let tripId = UUID()
        let userId = UUID()
        vm.expenses = [
            Expense(tripId: tripId, paidBy: userId, title: "A", amount: 300),
            Expense(tripId: tripId, paidBy: userId, title: "B", amount: 200),
        ]
        #expect(vm.budgetRemaining == 500.0)
        #expect(vm.budgetProgress! == 0.5)
    }

    @Test("budgetProgress exceeds 1 when over budget")
    @MainActor
    func budgetOverspent() {
        let vm = ExpensesViewModel(trip: makeTrip(budget: 100))
        vm.expenses = [
            Expense(tripId: UUID(), paidBy: UUID(), title: "A", amount: 150),
        ]
        #expect(vm.budgetRemaining! == -50.0)
        #expect(vm.budgetProgress! == 1.5)
    }

    @Test("memberBalances computes net balance from expenses and splits")
    @MainActor
    func memberBalances() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let tripId = UUID()
        let alice = UUID()
        let bob = UUID()

        // Alice paid $100, split equally between Alice and Bob ($50 each)
        vm.expenses = [
            Expense(
                tripId: tripId, paidBy: alice, title: "Dinner", amount: 100,
                splitType: .equal,
                splits: [
                    ExpenseSplit(expenseId: UUID(), userId: alice, amount: 50),
                    ExpenseSplit(expenseId: UUID(), userId: bob, amount: 50),
                ]
            ),
        ]

        // We need members for name resolution
        // Since we can't easily create TripMembers, the balances will show "Unknown"
        let balances = vm.memberBalances
        #expect(balances.count == 2)

        // Alice: paid 100, owes 50, net = +50
        let aliceBalance = balances.first(where: { $0.userId == alice })
        #expect(aliceBalance?.totalPaid == 100)
        #expect(aliceBalance?.totalOwed == 50)
        #expect(aliceBalance?.netBalance == 50)

        // Bob: paid 0, owes 50, net = -50
        let bobBalance = balances.first(where: { $0.userId == bob })
        #expect(bobBalance?.totalPaid == 0)
        #expect(bobBalance?.totalOwed == 50)
        #expect(bobBalance?.netBalance == -50)
    }

    @Test("Someone who left the trip keeps their name on what they owe")
    @MainActor
    func balancesNameFormerMembers() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let alice = Profile(id: UUID(), email: "a@example.com", fullName: "Alice")
        let bob = Profile(id: UUID(), email: "b@example.com", fullName: "Bob")
        // Neither is in `members`, as after leaving.
        vm.expenses = [
            Expense(
                tripId: UUID(), paidBy: alice.id, title: "Dinner", amount: 100, splitType: .equal,
                splits: [
                    ExpenseSplit(expenseId: UUID(), userId: alice.id, amount: 50, profile: alice),
                    ExpenseSplit(expenseId: UUID(), userId: bob.id, amount: 50, profile: bob),
                ],
                paidByProfile: alice
            ),
        ]

        #expect(vm.settlements.map(\.from.name) == ["Bob"])
        #expect(vm.settlements.map(\.to.name) == ["Alice"])

        vm.expenses[0].splits?[1].isSettled = true
        #expect(vm.settledGroups.map(\.debtorName) == ["Bob"])
        #expect(vm.settledGroups.map(\.payerName) == ["Alice"])
    }

    @Test("settlements keep each debt between the two people who share it")
    @MainActor
    func settlements() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let tripId = UUID()
        let alice = UUID()
        let bob = UUID()
        let charlie = UUID()

        // Alice paid $120, split equally 3 ways ($40 each)
        // Bob paid $60, split equally 3 ways ($20 each)
        vm.expenses = [
            Expense(
                tripId: tripId, paidBy: alice, title: "Dinner", amount: 120,
                splitType: .equal,
                splits: [
                    ExpenseSplit(expenseId: UUID(), userId: alice, amount: 40),
                    ExpenseSplit(expenseId: UUID(), userId: bob, amount: 40),
                    ExpenseSplit(expenseId: UUID(), userId: charlie, amount: 40),
                ]
            ),
            Expense(
                tripId: tripId, paidBy: bob, title: "Taxi", amount: 60,
                splitType: .equal,
                splits: [
                    ExpenseSplit(expenseId: UUID(), userId: alice, amount: 20),
                    ExpenseSplit(expenseId: UUID(), userId: bob, amount: 20),
                    ExpenseSplit(expenseId: UUID(), userId: charlie, amount: 20),
                ]
            ),
        ]

        // Alice: paid 120, owes 60 (40+20), net = +60
        // Bob: paid 60, owes 60 (40+20), net = 0
        // Charlie: paid 0, owes 60 (40+20), net = -60
        let balances = vm.memberBalances
        let aliceBalance = balances.first(where: { $0.userId == alice })
        let bobBalance = balances.first(where: { $0.userId == bob })
        let charlieBalance = balances.first(where: { $0.userId == charlie })

        #expect(aliceBalance?.netBalance == 60)
        #expect(bobBalance?.netBalance == 0)
        #expect(charlieBalance?.netBalance == -60)

        // Bob owes Alice 40 less the 20 Alice owes Bob. Charlie owes each directly.
        let settlements = vm.settlements
        func amount(_ from: UUID, _ to: UUID) -> Double? {
            settlements.first { $0.from.userId == from && $0.to.userId == to }?.amount
        }
        #expect(settlements.count == 3)
        #expect(amount(charlie, alice) == 40)
        #expect(amount(charlie, bob) == 20)
        #expect(amount(bob, alice) == 20)
    }

    /// An expense split evenly, with split amounts rounded as the database does.
    private func shared(_ amount: Double, paidBy: UUID, between people: [UUID]) -> Expense {
        let id = UUID()
        let share = (amount / Double(people.count) * 100).rounded() / 100
        return Expense(
            id: id, tripId: UUID(), paidBy: paidBy, title: "Shared", amount: amount, splitType: .equal,
            splits: people.map { ExpenseSplit(expenseId: id, userId: $0, amount: share) }
        )
    }

    @MainActor
    private func settle(_ ids: [UUID], in vm: ExpensesViewModel) {
        for e in vm.expenses.indices {
            for s in (vm.expenses[e].splits ?? []).indices where ids.contains(vm.expenses[e].splits![s].id) {
                vm.expenses[e].splits![s].isSettled = true
            }
        }
    }

    @Test("Marking a settlement paid clears the debt instead of reversing it")
    @MainActor
    func markPaidClearsBothDirections() throws {
        let vm = ExpensesViewModel(trip: makeTrip(currency: "CAD"))
        let dev = UUID(), tim = UUID()
        vm.expenses = [
            shared(100, paidBy: dev, between: [dev, tim]),
            shared(60, paidBy: tim, between: [dev, tim]),
        ]

        let settlement = try #require(vm.settlements.first)
        #expect(settlement.from.userId == tim)
        #expect(settlement.to.userId == dev)
        #expect(settlement.amount == 20)

        settle(vm.splitIds(for: settlement), in: vm)

        #expect(vm.settlements.isEmpty)
        #expect(vm.memberBalances.allSatisfy { $0.isSettled })

        let group = try #require(vm.settledGroups.first)
        #expect(vm.settledGroups.count == 1)
        #expect(group.debtorId == tim)
        #expect(group.amount == 20)
        #expect(group.splitIds.count == 2)
    }

    @Test("Every settlement can be marked paid, including in a chain of three")
    @MainActor
    func everySettlementCanBePaid() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let dev = UUID(), tim = UUID(), sara = UUID()
        vm.expenses = [
            shared(90, paidBy: dev, between: [dev, tim, sara]),
            shared(60, paidBy: sara, between: [sara, tim]),
            shared(100, paidBy: tim, between: [dev, tim, sara]),
        ]

        var rounds = 0
        while let next = vm.settlements.first, rounds < 10 {
            let ids = vm.splitIds(for: next)
            #expect(!ids.isEmpty)
            settle(ids, in: vm)
            rounds += 1
        }

        #expect(vm.settlements.isEmpty)
        #expect(vm.memberBalances.allSatisfy { $0.isSettled })
    }

    @Test("A Full Amount expense is the payer's own cost")
    @MainActor
    func fullAmountOwesNothing() throws {
        let vm = ExpensesViewModel(trip: makeTrip())
        let ana = UUID(), ben = UUID(), cy = UUID()
        vm.expenses = [
            Expense(tripId: UUID(), paidBy: ana, title: "Hotel", amount: 500, splitType: .full),
            shared(60, paidBy: ben, between: [ben, cy]),
        ]

        #expect(vm.memberBalances.first { $0.userId == ana }?.netBalance == 0)
        #expect(vm.settlements.count == 1)
        let settlement = try #require(vm.settlements.first)
        #expect(settlement.from.userId == cy)
        #expect(settlement.to.userId == ben)
        #expect(settlement.amount == 30)
    }

    @Test("Balances add up to zero when a split leaves a spare cent")
    @MainActor
    func balancesAddUpToZero() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let people = [UUID(), UUID(), UUID()]
        vm.expenses = [shared(100, paidBy: people[0], between: people)]

        let total = vm.memberBalances.reduce(0) { $0 + $1.netBalance }
        #expect(abs(total) < 0.001)
    }

    @Test("Balances use the trip's currency")
    @MainActor
    func balancesUseTripCurrency() throws {
        let vm = ExpensesViewModel(trip: makeTrip(currency: "JPY"))
        let dev = UUID(), tim = UUID()
        vm.expenses = [shared(1000, paidBy: dev, between: [dev, tim])]

        #expect(vm.memberBalances.allSatisfy { $0.currencyCode == "JPY" })
        let settlement = try #require(vm.settlements.first)
        #expect(settlement.formattedAmount == Expense(tripId: UUID(), paidBy: dev, title: "", amount: 500, currency: "JPY").formattedAmount)
    }

    @Test("Renaming an expense leaves every share alone")
    @MainActor
    func renamingKeepsShares() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let expense = shared(100, paidBy: UUID(), between: [UUID(), UUID(), UUID()])
        vm.populateFormFromExpense(expense)
        vm.expenseTitle = "New name"

        let changes = vm.splitChanges(editing: expense, totalAmount: 100, fxRate: nil)
        #expect(changes.save.isEmpty)
        #expect(changes.remove.isEmpty)
    }

    @Test("A custom share in another currency isn't changed by rounding")
    @MainActor
    func customForeignSharesKept() {
        let vm = ExpensesViewModel(trip: makeTrip(currency: "JPY"))
        let a = UUID(), b = UUID(), id = UUID()
        let expense = Expense(
            id: id, tripId: UUID(), paidBy: a, title: "Lunch", amount: 10000, currency: "JPY",
            originalAmount: 66.67, originalCurrency: "USD", fxRate: 150, splitType: .custom,
            splits: [
                ExpenseSplit(expenseId: id, userId: a, amount: 5000),
                ExpenseSplit(expenseId: id, userId: b, amount: 5000),
            ]
        )
        vm.populateFormFromExpense(expense)
        #expect(vm.splitChanges(editing: expense, totalAmount: 10000, fxRate: 150).save.isEmpty)

        vm.customSplits[b] = "20.00"
        let changes = vm.splitChanges(editing: expense, totalAmount: 10000, fxRate: 150)
        #expect(changes.save.map(\.userId) == [b])
        #expect(changes.save.first?.amount == 3000)
    }

    @Test("Editing who shares an expense only touches what changed")
    @MainActor
    func editingMembers() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let a = UUID(), b = UUID(), c = UUID()
        let expense = shared(90, paidBy: a, between: [a, b])
        vm.populateFormFromExpense(expense)
        vm.selectedMembers = [a, c]

        let changes = vm.splitChanges(editing: expense, totalAmount: 90, fxRate: nil)
        #expect(changes.save.map(\.userId) == [c])
        #expect(changes.remove == [b])
    }

    @Test("Imported estimates are converted to the trip's currency")
    @MainActor
    func importConverts() throws {
        let vm = ExpensesViewModel(trip: makeTrip(currency: "CAD"))
        let dinner = Activity(dayId: UUID(), title: "Dinner", costEstimate: 5000, currency: "JPY", sortOrder: 0)

        let payload = try #require(vm.estimatePayload(for: dinner, paidBy: UUID(), rate: 0.0095))
        #expect(payload.amount == 47.5)
        #expect(payload.currency == "CAD")
        #expect(payload.originalAmount == 5000)
        #expect(payload.originalCurrency == "JPY")
        #expect(payload.fxRate == 0.0095)

        let museum = Activity(dayId: UUID(), title: "Museum", costEstimate: 20, currency: "CAD", sortOrder: 1)
        let same = try #require(vm.estimatePayload(for: museum, paidBy: UUID(), rate: 1))
        #expect(same.amount == 20)
        #expect(same.originalCurrency == nil)
        #expect(same.fxRate == nil)
    }

    @Test("Removing a description sends an explicit null")
    func clearedDescriptionIsSent() throws {
        let data = try JSONEncoder().encode(UpdateExpensePayload(title: "A", nullFields: [.description]))
        let dict = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(dict["description"] is NSNull)
        #expect(dict["amount"] == nil)
    }

    @Test("populateFormFromExpense sets all form fields")
    @MainActor
    func populateForm() {
        let vm = ExpensesViewModel(trip: makeTrip())
        let userId1 = UUID()
        let userId2 = UUID()
        let expenseId = UUID()

        let expense = Expense(
            tripId: UUID(), paidBy: UUID(), title: "Hotel",
            description: "2 nights", amount: 250, currency: "EUR",
            category: .accommodation, date: Date(),
            splitType: .custom,
            splits: [
                ExpenseSplit(expenseId: expenseId, userId: userId1, amount: 150),
                ExpenseSplit(expenseId: expenseId, userId: userId2, amount: 100),
            ]
        )

        vm.populateFormFromExpense(expense)

        #expect(vm.expenseTitle == "Hotel")
        #expect(vm.expenseDescription == "2 nights")
        #expect(vm.expenseAmountText == "250.00")
        #expect(vm.expenseCategory == .accommodation)
        #expect(vm.splitType == .custom)
        #expect(vm.selectedMembers.count == 2)
        #expect(vm.selectedMembers.contains(userId1))
        #expect(vm.selectedMembers.contains(userId2))
        #expect(vm.editingExpense != nil)
    }
}
