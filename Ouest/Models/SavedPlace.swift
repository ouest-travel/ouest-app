import CoreLocation
import MapKit

/// A place the user pinned to use on a later trip.
struct SavedPlace: Codable, Identifiable, Sendable, Hashable {
    let id: UUID
    var name: String
    var address: String?
    var city: String?
    var latitude: Double?
    var longitude: Double?
    var category: ActivityCategory
    var note: String?

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Cities A to Z, with places that have no city last.
    static func groupedByCity(_ places: [SavedPlace]) -> [(city: String, places: [SavedPlace])] {
        let other = "Other"
        return Dictionary(grouping: places) { $0.city?.isEmpty == false ? $0.city! : other }
            .map { (city: $0.key, places: $0.value) }
            .sorted { ($0.city == other ? 1 : 0, $0.city) < ($1.city == other ? 1 : 0, $1.city) }
    }

    /// Closest first, so pins in the city being planned lead the list.
    static func nearestFirst(_ places: [SavedPlace], to origin: CLLocationCoordinate2D?) -> [SavedPlace] {
        guard let origin else { return places }
        let here = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
        func distance(_ place: SavedPlace) -> Double {
            guard let c = place.coordinate else { return .greatestFiniteMagnitude }
            return here.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
        }
        return places.sorted { distance($0) < distance($1) }
    }
}

struct SavedPlaceDraft: Encodable, Sendable, Identifiable {
    var name: String
    var address: String?
    var city: String?
    var latitude: Double?
    var longitude: Double?
    var category: ActivityCategory
    var note: String?

    var id: String { "\(name)|\(address ?? "")" }

    enum CodingKeys: String, CodingKey {
        case name, address, city, latitude, longitude, category, note
    }

    /// Matches the database's rule for one pin per place (`idx_saved_places_unique`).
    func isSamePlace(as place: SavedPlace) -> Bool {
        func key(_ text: String?) -> String { (text ?? "").lowercased() }
        return key(name) == key(place.name)
            && key(address) == key(place.address)
            && key(city) == key(place.city)
    }

    /// This draft's note with the one already on the pin kept below it. Nil
    /// when there is nothing new to save.
    func note(addedTo existing: String?) -> String? {
        guard let note, !note.isEmpty else { return nil }
        guard let existing, !existing.isEmpty else { return note }
        guard !existing.contains(note) else { return nil }
        return String("\(note)\n\(existing)".prefix(500))
    }

    init(activity: Activity, fallbackCity: String?) {
        name = activity.title
        address = activity.locationName
        city = fallbackCity
        latitude = activity.latitude
        longitude = activity.longitude
        category = activity.category
    }

    init(mapItem: MKMapItem) {
        name = mapItem.name ?? "Unnamed place"
        address = mapItem.placemark.formattedAddress
        city = mapItem.placemark.locality
        latitude = mapItem.placemark.coordinate.latitude
        longitude = mapItem.placemark.coordinate.longitude
        category = ActivityCategory.from(pointOfInterest: mapItem.pointOfInterestCategory)
    }
}
