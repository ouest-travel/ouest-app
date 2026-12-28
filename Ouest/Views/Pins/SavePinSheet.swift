import SwiftUI
import TipKit

/// Points out the long-press, which nothing on screen suggests.
struct PinPlaceTip: Tip {
    var title: Text { Text("Pin the places you love") }
    var message: Text? { Text("Touch and hold a place to save it to My Pins for another trip.") }
    var image: Image? { Image(systemName: "mappin.circle") }
}

/// Confirms a pin, letting the user fix the name and say why it was good.
struct SavePinSheet: View {
    @State var draft: SavedPlaceDraft
    var onSaved: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var isSaving = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Place") {
                    TextField("Name", text: $draft.name)
                    if let address = draft.address {
                        Text(address)
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                    }
                }
                Section("Note") {
                    TextField("What to order, when to go", text: $note, axis: .vertical)
                }
                if let message {
                    Text(message).foregroundStyle(OuestTheme.Colors.errorInk)
                }
            }
            .navigationTitle("Save to My Pins")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(isSaving || draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        isSaving = true
        var pin = draft
        pin.name = String(draft.name.trimmingCharacters(in: .whitespaces).prefix(160))
        pin.note = note.isEmpty ? nil : String(note.prefix(500))
        Task {
            do {
                try await SavedPlaceService.save(pin)
                HapticFeedback.success()
                PinPlaceTip().invalidate(reason: .actionPerformed)
                onSaved()
                dismiss()
            } catch {
                message = "Couldn't save the pin. Try again."
                isSaving = false
            }
        }
    }
}
