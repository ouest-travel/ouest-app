import MapKit
import SwiftUI

struct MyPinsView: View {
    @State private var places: [SavedPlace] = []
    @State private var isLoading = true
    @State private var failed = false
    @State private var showMap = false
    @State private var showSearch = false
    @State private var placeToAdd: SavedPlace?
    @State private var toast: OuestToast?

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
            } else if failed {
                ContentUnavailableView {
                    Label("Couldn't load your pins", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
            } else if places.isEmpty {
                ContentUnavailableView {
                    Label("Keep the places you love", systemImage: "mappin.circle")
                } description: {
                    Text("Touch and hold a place in an itinerary, or search for one here.")
                } actions: {
                    Button("Find a Place") { showSearch = true }
                }
            } else if showMap {
                pinMap
            } else {
                pinList
            }
        }
        .navigationTitle("My Pins")
        .toolbar {
            if !places.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showMap.toggle() } label: {
                        Image(systemName: showMap ? "list.bullet" : "map")
                    }
                    .accessibilityLabel(showMap ? "Show list" : "Show map")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSearch = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Pin a place")
            }
        }
        .task { await load() }
        .sheet(isPresented: $showSearch) {
            PinSearchView { Task { await load() } }
        }
        .sheet(item: $placeToAdd) { place in
            AddPinToTripView(place: place) { tripTitle in
                toast = .success("Added to \(tripTitle)")
            }
        }
        .ouestToast($toast)
    }

    private var pinList: some View {
        List {
            ForEach(SavedPlace.groupedByCity(places), id: \.city) { group in
                Section(group.city) {
                    ForEach(group.places) { place in
                        PinRow(place: place) {
                            Menu {
                                Button("Add to Trip", systemImage: "calendar.badge.plus") {
                                    placeToAdd = place
                                }
                                if let coordinate = place.coordinate {
                                    Button("Open in Maps", systemImage: "map") {
                                        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
                                        item.name = place.name
                                        item.openInMaps()
                                    }
                                }
                                Button("Remove Pin", systemImage: "trash", role: .destructive) {
                                    remove(place)
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Options for \(place.name)")
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { remove(place) }
                        }
                    }
                }
            }
        }
        .refreshable { await load() }
    }

    private var pinMap: some View {
        Map {
            ForEach(places) { place in
                if let coordinate = place.coordinate {
                    Marker(place.name, systemImage: place.category.icon, coordinate: coordinate)
                        .tint(place.category.color)
                }
            }
        }
    }

    private func load() async {
        do {
            places = try await SavedPlaceService.fetch()
            failed = false
        } catch {
            failed = places.isEmpty
        }
        isLoading = false
    }

    private func remove(_ place: SavedPlace) {
        Task {
            do {
                try await SavedPlaceService.delete(id: place.id)
                places.removeAll { $0.id == place.id }
            } catch {
                toast = .failure("Couldn't remove the pin. Try again.")
            }
        }
    }
}

struct PinRow<Accessory: View>: View {
    let place: SavedPlace
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: OuestTheme.Spacing.md) {
            Image(systemName: place.category.icon)
                .foregroundStyle(place.category.color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: OuestTheme.Spacing.xxs) {
                Text(place.name)
                    .font(OuestTheme.Typography.cardTitle)
                if let detail = place.note ?? place.address {
                    Text(detail)
                        .font(OuestTheme.Typography.caption)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            accessory
        }
    }
}

/// Pin somewhere that isn't in any itinerary yet.
private struct PinSearchView: View {
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var draft: SavedPlaceDraft?

    var body: some View {
        NavigationStack {
            List(results, id: \.self) { item in
                Button {
                    draft = SavedPlaceDraft(mapItem: item)
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.name ?? "Unnamed place")
                            .foregroundStyle(OuestTheme.Colors.textPrimary)
                        if let address = item.placemark.formattedAddress {
                            Text(address)
                                .font(OuestTheme.Typography.caption)
                                .foregroundStyle(OuestTheme.Colors.textSecondary)
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Restaurant, place and city")
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, query.count >= 2 else { return }
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = query
                results = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
            }
            .navigationTitle("Pin a Place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $draft) { draft in
                SavePinSheet(draft: draft) {
                    onSaved()
                    dismiss()
                }
            }
        }
    }
}

/// Pick a trip, then a day.
private struct AddPinToTripView: View {
    let place: SavedPlace
    var onAdded: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var trips: [Trip]?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Group {
                if let trips {
                    List {
                        if let message {
                            Text(message).foregroundStyle(OuestTheme.Colors.errorInk)
                        }
                        if trips.isEmpty {
                            Text("Create a trip first, then add this place to it.")
                        }
                        ForEach(trips) { trip in
                            NavigationLink(trip.title) {
                                DayPicker(trip: trip) { add(to: $0, of: trip) }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Add to Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                do {
                    trips = try await TripService.fetchMyTrips().filter { $0.status != .completed }
                } catch {
                    trips = []
                    message = "Couldn't load your trips. Try again."
                }
            }
        }
    }

    private func add(to day: ItineraryDay, of trip: Trip) {
        Task {
            do {
                _ = try await SavedPlaceService.add(place, to: day)
                HapticFeedback.success()
                onAdded(trip.title)
                dismiss()
            } catch {
                message = "Couldn't add it. You may only have view access to that trip."
            }
        }
    }

    private struct DayPicker: View {
        let trip: Trip
        var onPick: (ItineraryDay) -> Void
        @State private var days: [ItineraryDay]?
        @Environment(\.dismiss) private var back

        var body: some View {
            Group {
                if let days, days.isEmpty {
                    ContentUnavailableView("No days yet", systemImage: "calendar",
                                           description: Text("Add days in this trip's itinerary first."))
                } else if let days {
                    List(days) { day in
                        Button(day.displayTitle) {
                            back()
                            onPick(day)
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(trip.title)
            .task { days = (try? await ItineraryService.fetchDays(tripId: trip.id)) ?? [] }
        }
    }
}
