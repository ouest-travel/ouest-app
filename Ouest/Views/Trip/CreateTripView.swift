import SwiftUI
import PhotosUI

struct CreateTripView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel = TripDetailViewModel()
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var coverPreview: Image?
    @State private var appeared = false
    @State private var hasError = false
    @State private var showCountryPicker = false

    /// Called on successful creation (optional)
    var onCreated: ((Trip) -> Void)?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: OuestTheme.Spacing.xxl) {
                    coverImagePicker
                        .fadeSlideIn(isVisible: appeared, delay: 0.0)

                    tripDetailsSection
                        .fadeSlideIn(isVisible: appeared, delay: 0.1)

                    dateSection
                        .fadeSlideIn(isVisible: appeared, delay: 0.15)

                    destinationCountriesSection
                        .fadeSlideIn(isVisible: appeared, delay: 0.18)

                    budgetSection
                        .fadeSlideIn(isVisible: appeared, delay: 0.22)

                    optionsSection
                        .fadeSlideIn(isVisible: appeared, delay: 0.26)

                    if let error = viewModel.failureDetail {
                        Text(error)
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.error)
                            .multilineTextAlignment(.center)
                            .shakeOnError(hasError)
                            .transition(.opacity.combined(with: .scale))
                    }

                    OuestButton(
                        title: "Create Trip",
                        isLoading: viewModel.isSaving
                    ) {
                        Task {
                            if let trip = await viewModel.createTrip() {
                                HapticFeedback.success()
                                onCreated?(trip)
                                dismiss()
                                await NotificationService.requestPermissionIfNeeded()
                            } else {
                                hasError.toggle()
                                HapticFeedback.error()
                            }
                        }
                    }
                    .disabled(!isFormValid)
                    .opacity(isFormValid ? 1.0 : 0.5)
                    .fadeSlideIn(isVisible: appeared, delay: 0.27)
                    .padding(.top, OuestTheme.Spacing.sm)
                }
                .padding(OuestTheme.Spacing.xl)
            }
            .navigationTitle("New Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        HapticFeedback.light()
                        dismiss()
                    }
                }
            }
            .onAppear {
                withAnimation(OuestTheme.Anim.smooth) {
                    appeared = true
                }
            }
            .sheet(isPresented: $showCountryPicker) {
                CountryPickerView(selectedCodes: $viewModel.countryCodes)
            }
        }
    }

    private var isFormValid: Bool {
        !viewModel.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !viewModel.destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Cover Image Picker

    private var coverImagePicker: some View {
        PhotosPicker(selection: $selectedPhoto, matching: .images) {
            ZStack {
                if let coverPreview {
                    coverPreview
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    LinearGradient(
                        colors: [.teal.opacity(0.3), .blue.opacity(0.3)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }

                VStack(spacing: OuestTheme.Spacing.sm) {
                    Image(systemName: coverPreview == nil ? "photo.badge.plus" : "arrow.triangle.2.circlepath")
                        .font(.title2)
                        .symbolEffect(.bounce, value: coverPreview != nil)
                    Text(coverPreview == nil ? "Add Cover Photo" : "Change Photo")
                        .font(OuestTheme.Typography.caption)
                        .fontWeight(.medium)
                }
                .foregroundStyle(.white)
                .padding(OuestTheme.Spacing.md)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
            }
            // Bound width so a wide selected photo doesn't expand the picker
            // wider than its row. .scaledToFill preserves aspect ratio at the
            // given height, so otherwise an oversized image would push the
            // surrounding form left.
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.lg))
        }
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 2)
        .pressEffect(scale: 0.97)
        .onChange(of: selectedPhoto) {
            Task {
                if let data = try? await selectedPhoto?.loadTransferable(type: Data.self) {
                    viewModel.coverImageData = data
                    if let uiImage = UIImage(data: data) {
                        withAnimation(OuestTheme.Anim.smooth) {
                            coverPreview = Image(uiImage: uiImage)
                        }
                        HapticFeedback.selection()
                    }
                }
            }
        }
    }

    // MARK: - Trip Details

    private var tripDetailsSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.md) {
            sectionHeader("Details", icon: "pencil.line")

            OuestTextField(text: $viewModel.title, placeholder: "Trip name (e.g. Summer in Paris)")
                .textInputAutocapitalization(.words)

            OuestTextField(text: $viewModel.destination, placeholder: "Destination (e.g. Paris, France)")
                .textInputAutocapitalization(.words)

            TextField("What's this trip about?", text: $viewModel.description, axis: .vertical)
                .lineLimit(3...6)
                .padding(OuestTheme.Spacing.lg)
                .background(OuestTheme.Colors.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
        }
    }

    // MARK: - Destination Countries

    private var destinationCountriesSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.md) {
            sectionHeader("Destination Countries", icon: "globe")

            if !viewModel.countryCodes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: OuestTheme.Spacing.sm) {
                        ForEach(viewModel.countryCodes, id: \.self) { code in
                            HStack(spacing: OuestTheme.Spacing.xs) {
                                Text(EntryRequirementService.flag(for: code))
                                Text(EntryRequirementService.countryName(for: code))
                                    .font(OuestTheme.Typography.caption)
                                    .fontWeight(.medium)
                            }
                            .padding(.horizontal, OuestTheme.Spacing.md)
                            .padding(.vertical, OuestTheme.Spacing.sm)
                            .background(OuestTheme.Colors.brandLight)
                            .clipShape(Capsule())
                        }
                    }
                }
            }

            Button {
                HapticFeedback.light()
                showCountryPicker = true
            } label: {
                HStack {
                    Image(systemName: "plus.circle.fill")
                    Text(viewModel.countryCodes.isEmpty ? "Add Countries" : "Edit Countries")
                        .fontWeight(.medium)
                }
                .font(.subheadline)
                .foregroundStyle(OuestTheme.Colors.brand)
                .frame(maxWidth: .infinity)
                .padding(.vertical, OuestTheme.Spacing.md)
                .background(OuestTheme.Colors.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
            }
        }
    }

    // MARK: - Dates

    private var dateSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.md) {
            HStack {
                sectionHeader("Dates", icon: "calendar")
                Spacer()
                Toggle("", isOn: $viewModel.hasDates)
                    .labelsHidden()
                    .tint(OuestTheme.Colors.brand)
            }

            if viewModel.hasDates {
                TripDateRangePicker(
                    startDate: $viewModel.startDate,
                    endDate: $viewModel.endDate
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(OuestTheme.Anim.smooth, value: viewModel.hasDates)
    }

    // MARK: - Budget

    private static let currencies: [(code: String, symbol: String)] = [
        ("USD", "$"), ("EUR", "€"), ("GBP", "£"), ("CAD", "C$"),
        ("JPY", "¥"), ("AUD", "A$"), ("CHF", "CHF")
    ]

    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.md) {
            HStack {
                sectionHeader("Budget", icon: "dollarsign.circle")
                Spacer()
                Toggle("", isOn: $viewModel.hasBudget)
                    .labelsHidden()
                    .tint(OuestTheme.Colors.brand)
            }

            if viewModel.hasBudget {
                VStack(spacing: OuestTheme.Spacing.md) {
                    // Currency picker
                    HStack {
                        Text("Currency")
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                        Spacer()
                        Picker("Currency", selection: $viewModel.currency) {
                            ForEach(Self.currencies, id: \.code) { curr in
                                Text("\(curr.symbol) \(curr.code)").tag(curr.code)
                            }
                        }
                        .tint(OuestTheme.Colors.brand)
                    }

                    // Budget amount
                    HStack(spacing: OuestTheme.Spacing.sm) {
                        Text(Self.currencies.first(where: { $0.code == viewModel.currency })?.symbol ?? "$")
                            .font(.title3)
                            .fontWeight(.semibold)
                            .foregroundStyle(OuestTheme.Colors.brand)
                            .frame(width: 28)

                        TextField("0", text: $viewModel.budgetText)
                            .keyboardType(.decimalPad)
                            .font(.title3)
                            .fontWeight(.medium)
                    }
                    .padding(OuestTheme.Spacing.md)
                    .background(OuestTheme.Colors.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(OuestTheme.Anim.smooth, value: viewModel.hasBudget)
    }

    // MARK: - Options

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: OuestTheme.Spacing.md) {
            sectionHeader("Options", icon: "gearshape")

            Toggle(isOn: $viewModel.isPublic) {
                HStack(spacing: 10) {
                    Image(systemName: viewModel.isPublic ? "globe" : "lock.fill")
                        .foregroundStyle(viewModel.isPublic ? OuestTheme.Colors.success : OuestTheme.Colors.textSecondary)
                        .frame(width: 20)
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: OuestTheme.Spacing.xxs) {
                        Text(viewModel.isPublic ? "Public" : "Private")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Text(viewModel.isPublic ? "Anyone can discover this trip" : "Only invited members can see")
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                    }
                }
            }
            .tint(OuestTheme.Colors.brand)
            .padding(OuestTheme.Spacing.md)
            .background(OuestTheme.Colors.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))

            // Expenses are the group's money, so sharing them is a separate choice.
            if viewModel.isPublic {
                Toggle(isOn: $viewModel.expensesPublic) {
                    HStack(spacing: 10) {
                        Image(systemName: "creditcard")
                            .foregroundStyle(viewModel.expensesPublic ? OuestTheme.Colors.success : OuestTheme.Colors.textSecondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: OuestTheme.Spacing.xxs) {
                            Text("Show expenses")
                                .font(.subheadline)
                                .fontWeight(.medium)
                            Text(viewModel.expensesPublic ? "Anyone viewing can see them" : "Only trip members can see them")
                                .font(OuestTheme.Typography.caption)
                                .foregroundStyle(OuestTheme.Colors.textSecondary)
                        }
                    }
                }
                .tint(OuestTheme.Colors.brand)
                .padding(OuestTheme.Spacing.md)
                .background(OuestTheme.Colors.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
                .transition(.opacity)
            }
        }
        .animation(OuestTheme.Anim.quick, value: viewModel.isPublic)
    }

    // MARK: - Section Header

    private func sectionHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: OuestTheme.Spacing.sm) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(OuestTheme.Colors.brand)
            Text(title)
                .font(OuestTheme.Typography.sectionTitle)
        }
    }
}

#Preview {
    CreateTripView()
}
