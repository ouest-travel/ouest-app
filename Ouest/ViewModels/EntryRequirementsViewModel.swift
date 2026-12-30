import Foundation
import Observation

/// Manages state for the entry requirements view — fetches visa data from Travel Buddy API.
@MainActor @Observable
final class EntryRequirementsViewModel {
    var results: [EntryRequirementResult] = []
    var passportCountry: String?
    var isLoading = false
    var needsNationality = false
    var needsCountryCodes = false
    /// The trip only visits the traveller's own country.
    var staysHome = false
    /// Nil until loaded, and if it can't be, so the screen never guesses.
    var documentStatus: TripDocumentStatus?
    var toast: OuestToast?

    private var savedStatus: TripDocumentStatus?
    private var isSavingDocuments = false

    var documents: [TravelDocument] { TravelDocument.checklist(for: results) }

    /// Load visa requirements for each destination country in the trip.
    func loadRequirements(for trip: Trip, userNationality: String?) async {
        // Validate passport nationality
        guard let passport = userNationality, !passport.isEmpty else {
            needsNationality = true
            return
        }
        needsNationality = false

        // Validate destination countries
        guard let destinations = trip.countryCodes, !destinations.isEmpty else {
            needsCountryCodes = true
            return
        }

        passportCountry = passport
        needsCountryCodes = false

        // Nobody needs a visa for their own country, and the lookup refuses it.
        let home = EntryRequirementService.normalizeToAlpha2(passport)
        let abroad = destinations.filter { EntryRequirementService.normalizeToAlpha2($0) != home }
        staysHome = abroad.isEmpty
        guard !staysHome else {
            results = []
            return
        }
        isLoading = true

        results = await EntryRequirementService.checkVisas(
            passport: passport,
            destinations: abroad
        )

        isLoading = false
    }

    // MARK: - Travel Documents

    /// Nothing is written until the traveller ticks something, so looking up
    /// a trip to see what it would take leaves no trace.
    func loadDocumentStatus(tripId: UUID, userId: UUID) async {
        do {
            savedStatus = try await EntryRequirementService.documentStatus(tripId: tripId, userId: userId)
            documentStatus = savedStatus ?? TripDocumentStatus(tripId: tripId, userId: userId)
        } catch {
            documentStatus = nil
        }
    }

    func toggle(_ document: TravelDocument) async {
        guard var status = documentStatus else { return }
        if let index = status.done.firstIndex(of: document.id) {
            status.done.remove(at: index)
        } else {
            status.done.append(document.id)
        }
        status.remaining = remaining(in: status)
        documentStatus = status
        status.remaining == [] ? HapticFeedback.success() : HapticFeedback.selection()
        await saveDocuments()
    }

    /// What a country asks for can change after the last tick. Puts the saved
    /// answer right, but only when every country could be looked up.
    func refreshRemaining() async {
        guard var status = savedStatus, !results.isEmpty, results.allSatisfy(\.isSuccess) else { return }
        status.remaining = remaining(in: status)
        documentStatus = status
        await saveDocuments()
    }

    private func remaining(in status: TripDocumentStatus) -> [String] {
        documents.filter { !status.done.contains($0.id) }.map(\.reminderName)
    }

    /// Ticks show straight away. Any made during a save go out in the next
    /// one, and a failed save goes back to what the server has.
    private func saveDocuments() async {
        guard !isSavingDocuments else { return }
        isSavingDocuments = true
        defer { isSavingDocuments = false }

        while let status = documentStatus, status != savedStatus {
            do {
                try await EntryRequirementService.saveDocumentStatus(status)
                savedStatus = status
            } catch {
                documentStatus = savedStatus ?? TripDocumentStatus(tripId: status.tripId, userId: status.userId)
                HapticFeedback.error()
                toast = .failure("Couldn't save your checklist")
                return
            }
        }
    }
}
