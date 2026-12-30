import Foundation

// MARK: - Entry Requirement Service

enum EntryRequirementService {

    // MARK: - API Calls

    /// Fetch visa requirements for a single passport → destination pair. The
    /// `visa-check` Edge Function asks the Travel Buddy API, so its key stays
    /// on the server.
    static func checkVisa(passport: String, destination: String) async throws -> VisaCheckData {
        let reply: VisaCheckReply = try await SupabaseManager.client.functions.invoke(
            "visa-check",
            options: .init(body: [
                "passport": normalizeToAlpha2(passport),
                "destination": normalizeToAlpha2(destination)
            ])
        )
        guard reply.success, let data = reply.data else {
            throw EntryRequirementError.lookupFailed(reply.error ?? "Couldn't check this country right now.")
        }
        return data
    }

    /// Fetch requirements for multiple destinations (sequential to respect rate limits).
    /// Returns results for each destination — individual failures don't crash the batch.
    static func checkVisas(passport: String, destinations: [String]) async -> [EntryRequirementResult] {
        var results: [EntryRequirementResult] = []

        for (index, dest) in destinations.enumerated() {
            // Small delay between requests to respect rate limits
            if index > 0 {
                try? await Task.sleep(for: .milliseconds(300))
            }

            do {
                let response = try await checkVisa(passport: passport, destination: dest)
                results.append(EntryRequirementResult(
                    destinationCode: dest,
                    destinationName: response.destination.name,
                    response: response,
                    error: nil
                ))
            } catch {
                results.append(EntryRequirementResult(
                    destinationCode: dest,
                    destinationName: countryName(for: dest),
                    response: nil,
                    error: error.localizedDescription
                ))
            }
        }

        return results
    }

    // MARK: - Travel Documents

    /// What this traveller has ticked off for the trip, or nil if nothing yet.
    static func documentStatus(tripId: UUID, userId: UUID) async throws -> TripDocumentStatus? {
        let rows: [TripDocumentStatus] = try await SupabaseManager.client
            .from("trip_document_status")
            .select()
            .eq("trip_id", value: tripId)
            .eq("user_id", value: userId)
            .execute()
            .value
        return rows.first
    }

    static func saveDocumentStatus(_ status: TripDocumentStatus) async throws {
        try await SupabaseManager.client
            .from("trip_document_status")
            .upsert(status, onConflict: "trip_id,user_id")
            .execute()
    }

    // MARK: - Country Helpers

    /// Normalize a country code to ISO alpha-2 (handles alpha-3 from NationalityPickerView).
    static func normalizeToAlpha2(_ code: String) -> String {
        let upper = code.uppercased()
        if upper.count == 2 { return upper }
        if let country = CountryHelper.country(for: upper) {
            return country.alpha2
        }
        return upper
    }

    /// Localized country name from an ISO country code (alpha-2 or alpha-3).
    static func countryName(for code: String) -> String {
        let alpha2 = normalizeToAlpha2(code)
        return Locale.current.localizedString(forRegionCode: alpha2) ?? code
    }

    /// Emoji flag from an ISO country code (alpha-2 or alpha-3, e.g. "US" → "🇺🇸").
    static func flag(for code: String) -> String {
        let alpha2 = normalizeToAlpha2(code)
        let base: UInt32 = 127397
        return alpha2.unicodeScalars.compactMap {
            UnicodeScalar(base + $0.value).map(String.init)
        }.joined()
    }

    /// Sorted list of all countries for the country picker.
    static func allCountries() -> [(code: String, name: String)] {
        Locale.Region.isoRegions
            .map { region in
                let code = region.identifier
                let name = Locale.current.localizedString(forRegionCode: code) ?? code
                return (code: code, name: name)
            }
            .filter { $0.name != $0.code } // filter out codes that didn't resolve
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Errors

enum EntryRequirementError: LocalizedError, Sendable {
    case lookupFailed(String)

    var errorDescription: String? {
        switch self {
        case .lookupFailed(let message): message
        }
    }
}
