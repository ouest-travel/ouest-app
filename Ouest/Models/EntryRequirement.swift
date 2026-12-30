import Foundation
import SwiftUI

// MARK: - Travel Buddy API v2 Response Models

struct VisaCheckResponse: Codable, Sendable {
    let data: VisaCheckData
}

/// What the `visa-check` Edge Function answers.
struct VisaCheckReply: Decodable, Sendable {
    let success: Bool
    let data: VisaCheckData?
    let error: String?
}

struct VisaCheckData: Codable, Sendable {
    let passport: PassportInfo
    let destination: DestinationInfo
    let mandatoryRegistration: MandatoryRegistration?
    /// Every required form. The field above only ever holds the first.
    var mandatoryRegistrations: [MandatoryRegistration]? = nil
    let visaRules: VisaRules

    var registrations: [MandatoryRegistration] {
        mandatoryRegistrations ?? [mandatoryRegistration].compactMap { $0 }
    }

    enum CodingKeys: String, CodingKey {
        case passport, destination
        case mandatoryRegistration = "mandatory_registration"
        case mandatoryRegistrations = "mandatory_registrations"
        case visaRules = "visa_rules"
    }
}

struct PassportInfo: Codable, Sendable {
    let code: String
    let name: String
}

struct DestinationInfo: Codable, Sendable {
    let code: String
    let name: String
    let continent: String?
    let capital: String?
    let currencyCode: String?
    let currency: String?
    let passportValidity: String?
    let phoneCode: String?
    let timezone: String?
    let embassyUrl: String?

    enum CodingKeys: String, CodingKey {
        case code, name, continent, capital, currency, timezone
        case currencyCode = "currency_code"
        case passportValidity = "passport_validity"
        case phoneCode = "phone_code"
        case embassyUrl = "embassy_url"
    }
}

struct MandatoryRegistration: Codable, Sendable {
    let name: String
    let color: String?
    let link: String?
}

struct VisaRules: Codable, Sendable {
    let primaryRule: VisaRule?
    let secondaryRule: VisaRule?

    enum CodingKeys: String, CodingKey {
        case primaryRule = "primary_rule"
        case secondaryRule = "secondary_rule"
    }
}

struct VisaRule: Codable, Sendable {
    let name: String
    let duration: String?
    let color: String?
    let link: String?
}

// MARK: - Visa Color Mapping

enum VisaColor: String, Sendable {
    case green
    case blue
    case yellow
    case red
    case gray

    init(apiColor: String?) {
        switch apiColor?.lowercased() {
        case "green": self = .green
        case "blue": self = .blue
        case "yellow": self = .yellow
        case "red": self = .red
        default: self = .gray
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .green: .green
        case .blue: .blue
        case .yellow: .orange
        case .red: .red
        case .gray: .gray
        }
    }

    var icon: String {
        switch self {
        case .green: "checkmark.seal.fill"
        case .blue: "doc.text.fill"
        case .yellow: "exclamationmark.triangle.fill"
        case .red: "xmark.seal.fill"
        case .gray: "questionmark.circle.fill"
        }
    }
}

// MARK: - Display Wrapper

struct EntryRequirementResult: Identifiable, Sendable {
    let id = UUID()
    let destinationCode: String
    let destinationName: String
    let response: VisaCheckData?
    let error: String?

    var isSuccess: Bool { response != nil }
}

// MARK: - Travel Documents

/// What a traveller has ticked off on their own documents checklist for one trip.
struct TripDocumentStatus: Codable, Equatable, Sendable {
    let tripId: UUID
    let userId: UUID
    /// `TravelDocument` ids.
    var done: [String] = []
    /// What reminders say is left to sort. Empty ends them, nil means the list
    /// needs checking again. Saved because the database doesn't know visa rules,
    /// so it can't tell which documents this trip needs.
    var remaining: [String]?

    enum CodingKeys: String, CodingKey {
        case tripId = "trip_id"
        case userId = "user_id"
        case done, remaining
    }
}

/// One line of the documents checklist.
struct TravelDocument: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String?
    /// How a reminder names it, as in "Still to sort: Vietnam eVisa".
    let reminderName: String

    /// The passport, then whatever each country asks for. A country that
    /// couldn't be looked up stays on the list, so a failed lookup never
    /// passes for "nothing needed".
    static func checklist(for results: [EntryRequirementResult]) -> [TravelDocument] {
        let validity = results.compactMap { result in
            result.response?.destination.passportValidity
                .flatMap { $0.isEmpty ? nil : "\(result.destinationName): \($0)" }
        }
        let passport = TravelDocument(
            id: "passport",
            title: "Passport valid for long enough",
            detail: validity.isEmpty
                ? "Many countries want months left on it after you arrive."
                : validity.joined(separator: "\n"),
            reminderName: "passport check"
        )

        return [passport] + results.flatMap { result -> [TravelDocument] in
            let code = result.destinationCode.uppercased()
            guard let data = result.response else {
                return [TravelDocument(
                    id: "visa:\(code)",
                    title: "\(result.destinationName): check if you need a visa",
                    detail: nil,
                    reminderName: "\(result.destinationName) visa check"
                )]
            }
            var items: [TravelDocument] = []
            // The colour is the status. Green means no visa is needed.
            if let rule = data.visaRules.primaryRule, VisaColor(apiColor: rule.color) != .green {
                // Red rules are named "Visa required" and the like.
                let isRequired = VisaColor(apiColor: rule.color) == .red
                let names = [rule.name, data.visaRules.secondaryRule?.name].compactMap { $0 }
                items.append(TravelDocument(
                    id: "visa:\(code)",
                    title: "\(result.destinationName): \(names.joined(separator: " or "))",
                    detail: nil,
                    reminderName: "\(result.destinationName) \(isRequired ? "visa" : rule.name)"
                ))
            }
            return items + data.registrations.map {
                TravelDocument(
                    id: "registration:\(code):\($0.name)",
                    title: "\(result.destinationName): \($0.name)",
                    detail: "Register before you travel",
                    reminderName: "\(result.destinationName) \($0.name)"
                )
            }
        }
    }
}

extension Trip {
    /// Whether document reminders are still to come for a traveller with this
    /// nationality. Mirrors `send_travel_document_reminders` (migration 00044):
    /// an upcoming trip to at least one country other than their own.
    func hasDocumentReminders(nationality: String?, now: Date = Date()) -> Bool {
        guard status != .completed, let startDate, startDate > now else { return false }
        let home = nationality.map(EntryRequirementService.normalizeToAlpha2)
        return (countryCodes ?? []).contains { EntryRequirementService.normalizeToAlpha2($0) != home }
    }
}
