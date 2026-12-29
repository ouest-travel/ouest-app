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
    /// Nil until loaded, and if it can't be, so the screen never guesses.
    var documentsSorted: Bool?
    var isSavingDocuments = false
    var toast: OuestToast?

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
        isLoading = true

        results = await EntryRequirementService.checkVisas(
            passport: passport,
            destinations: destinations
        )

        isLoading = false
    }

    // MARK: - Travel Documents

    func loadDocumentStatus(tripId: UUID, userId: UUID) async {
        documentsSorted = try? await EntryRequirementService.areDocumentsSorted(tripId: tripId, userId: userId)
    }

    /// Shows the change straight away and puts it back if the save fails.
    func setDocumentsSorted(_ sorted: Bool, tripId: UUID, userId: UUID) async {
        guard !isSavingDocuments else { return }
        isSavingDocuments = true
        defer { isSavingDocuments = false }

        let previous = documentsSorted
        documentsSorted = sorted
        do {
            try await EntryRequirementService.setDocumentsSorted(sorted, tripId: tripId, userId: userId)
            HapticFeedback.success()
        } catch {
            documentsSorted = previous
            HapticFeedback.error()
            toast = .failure("Couldn't save your documents status")
        }
    }
}
