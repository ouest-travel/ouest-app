import Foundation
import Supabase

enum SupabaseManager {
    /// Custom JSON decoder that handles both PostgreSQL `timestamptz` ("2026-02-26T18:25:00+00:00")
    /// and `date` ("2026-02-26") column types. The default supabase-swift decoder only handles
    /// timestamps, causing decode failures on date-only columns like `start_date` and `end_date`.
    /// Shared decoder, also used by Realtime record decoding.
    static let postgrestDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)

            // Try ISO 8601 with fractional seconds (e.g. "2026-02-26T18:25:00.706905+00:00")
            let isoFractional = ISO8601DateFormatter()
            isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFractional.date(from: string) {
                return date
            }

            // Try ISO 8601 without fractional seconds (e.g. "2026-02-26T18:25:00+00:00")
            let isoStandard = ISO8601DateFormatter()
            isoStandard.formatOptions = [.withInternetDateTime]
            if let date = isoStandard.date(from: string) {
                return date
            }

            // Try date-only format (e.g. "2026-02-26") — PostgreSQL `date` columns.
            // Decoded as *local* midnight: a `date` has no timezone, and every
            // display path (DateFormatter, .formatted, Calendar.current) is
            // local. UTC midnight here showed "Nov 4" for a Nov 5 trip to
            // anyone west of Greenwich.
            let dateOnly = DateFormatter()
            dateOnly.dateFormat = "yyyy-MM-dd"
            dateOnly.locale = Locale(identifier: "en_US_POSIX")
            dateOnly.timeZone = .current
            if let date = dateOnly.date(from: string) {
                return date
            }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unable to decode date string: \(string)"
            )
        }
        return decoder
    }()

    /// Columns typed `date` in Postgres. They hold a calendar day, not an instant.
    private static let dateOnlyColumns: Set<String> = ["start_date", "end_date", "date", "entry_date"]

    /// Writes `date` columns as the *local* calendar day, mirroring the decoder.
    /// Sending an instant let Postgres keep the UTC day, which is a day off
    /// east of Greenwich, and in the evening west of it.
    static let postgrestEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            if let key = encoder.codingPath.last?.stringValue, dateOnlyColumns.contains(key) {
                try container.encode(localDay(date))
            } else {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                try container.encode(formatter.string(from: date))
            }
        }
        return encoder
    }()

    /// "yyyy-MM-dd" for the day `date` falls on where the user is.
    static func localDay(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }

    static let client = SupabaseClient(
        supabaseURL: URL(string: Secrets.supabaseURL)!,
        supabaseKey: Secrets.supabaseAnonKey,
        options: .init(
            db: .init(encoder: postgrestEncoder, decoder: postgrestDecoder),
            auth: .init(emitLocalSessionAsInitialSession: true)
        )
    )
}
