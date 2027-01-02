import SwiftUI
import PhotosUI

struct EditProfileView: View {
    @Environment(AuthViewModel.self) private var authViewModel
    @Environment(\.dismiss) private var dismiss

    // MARK: - Form State

    @State private var fullName = ""
    @State private var handle = ""
    @State private var bio = ""
    @State private var nationality = ""
    @State private var selectedInterests: Set<TravelInterest> = []

    // MARK: - Avatar State

    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarPreview: Image?
    @State private var avatarData: Data?
    @State private var removeAvatar = false

    // MARK: - UI State

    @State private var isSaving = false
    /// Generic / cross-field error shown at the bottom of the form (e.g. network).
    @State private var errorMessage: String?
    /// Per-field error messages — shown inline under the offending field, and
    /// turn that field's border red. Cleared when the user starts typing again.
    @State private var nameError: String?
    @State private var handleError: String?
    @State private var contentAppeared = false

    private let bioMaxLength = 300
    /// Handles must be 3–20 chars, lowercase letters / digits / underscores.
    /// Matches the convention we already enforce server-side via the trigger.
    private static let handleRegex = #"^[a-z0-9_]{3,20}$"#

    private var isFormValid: Bool {
        !fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: OuestTheme.Spacing.xxl) {
                    avatarSection
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0)

                    personalInfoSection
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0.1)

                    bioSection
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0.15)

                    interestsSection
                        .fadeSlideIn(isVisible: contentAppeared, delay: 0.2)

                    if let error = errorMessage {
                        Text(error)
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.error)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(OuestTheme.Spacing.xl)
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task { await saveProfile() }
                    }
                    .fontWeight(.semibold)
                    .disabled(isSaving || !isFormValid)
                }
            }
            .onAppear { populateForm() }
            .onChange(of: selectedPhoto) { _, newItem in
                Task { await loadPhoto(newItem) }
            }
            .task {
                withAnimation(OuestTheme.Anim.smooth) {
                    contentAppeared = true
                }
            }
        }
    }

    // MARK: - Avatar Section

    private var hasAvatar: Bool {
        avatarPreview != nil || (!removeAvatar && authViewModel.currentUser?.avatarUrl != nil)
    }

    private var avatarSection: some View {
        // PhotosPicker's label closure is @Sendable and nonisolated, so read
        // main-actor state here and hand the closure plain values.
        let preview = avatarPreview
        let currentAvatarUrl = removeAvatar ? nil : authViewModel.currentUser?.avatarUrl
        return VStack(spacing: OuestTheme.Spacing.md) {
            sectionHeader(icon: "camera.fill", title: "Profile Photo")

            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                ZStack(alignment: .bottomTrailing) {
                    if let preview {
                        preview
                            .resizable()
                            .scaledToFill()
                            .frame(width: 100, height: 100)
                            .clipShape(Circle())
                    } else {
                        AvatarView(url: currentAvatarUrl, size: 100)
                    }

                    // Camera badge
                    Circle()
                        .fill(OuestTheme.Colors.brand)
                        .frame(width: 32, height: 32)
                        .overlay {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.white)
                        }
                        .offset(x: 4, y: 4)
                }
            }

            if hasAvatar {
                Button(role: .destructive) {
                    HapticFeedback.selection()
                    withAnimation(OuestTheme.Anim.quick) {
                        avatarPreview = nil
                        avatarData = nil
                        selectedPhoto = nil
                        removeAvatar = true
                    }
                } label: {
                    Label("Remove Photo", systemImage: "trash")
                        .font(OuestTheme.Typography.caption)
                }
            }
        }
    }

    // MARK: - Personal Info Section

    private var personalInfoSection: some View {
        VStack(spacing: OuestTheme.Spacing.md) {
            sectionHeader(icon: "person.fill", title: "Personal Info")

            VStack(spacing: OuestTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OuestTheme.Spacing.xs) {
                    OuestTextField(
                        text: $fullName,
                        placeholder: "Full name",
                        hasError: nameError != nil
                    )
                    .textInputAutocapitalization(.words)
                    .onChange(of: fullName) { _, _ in nameError = nil }

                    if let nameError {
                        fieldError(nameError)
                    }
                }

                VStack(alignment: .leading, spacing: OuestTheme.Spacing.xs) {
                    HStack(spacing: OuestTheme.Spacing.xs) {
                        Text("@")
                            .font(.body)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                            .frame(width: 24)

                        TextField("handle", text: $handle)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.body)
                    }
                    .padding(.horizontal, OuestTheme.Spacing.md)
                    .frame(height: 50)
                    .background(OuestTheme.Colors.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.sm))
                    .overlay {
                        RoundedRectangle(cornerRadius: OuestTheme.Radius.sm)
                            .stroke(
                                handleError != nil ? OuestTheme.Colors.error : Color.clear,
                                lineWidth: 1.5
                            )
                    }
                    .animation(OuestTheme.Anim.quick, value: handleError)
                    .onChange(of: handle) { _, _ in handleError = nil }

                    if let handleError {
                        fieldError(handleError)
                    }
                }

                NationalityPickerField(selectedCode: $nationality)
            }
        }
    }

    /// Compact inline error label shown directly under an invalid field.
    private func fieldError(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(OuestTheme.Typography.micro)
            .foregroundStyle(OuestTheme.Colors.error)
            .transition(.opacity)
    }

    // MARK: - Bio Section

    private var bioSection: some View {
        VStack(spacing: OuestTheme.Spacing.md) {
            sectionHeader(icon: "text.quote", title: "Bio")

            VStack(alignment: .trailing, spacing: OuestTheme.Spacing.xs) {
                TextEditor(text: $bio)
                    .font(.body)
                    .frame(minHeight: 80, maxHeight: 120)
                    .scrollContentBackground(.hidden)
                    .padding(OuestTheme.Spacing.sm)
                    .background(OuestTheme.Colors.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.sm))
                    .onChange(of: bio) { _, newValue in
                        if newValue.count > bioMaxLength {
                            bio = String(newValue.prefix(bioMaxLength))
                        }
                    }

                Text("\(bio.count)/\(bioMaxLength)")
                    .font(OuestTheme.Typography.micro)
                    .foregroundStyle(
                        bio.count > bioMaxLength - 20
                        ? OuestTheme.Colors.warning
                        : OuestTheme.Colors.textSecondary
                    )
            }
        }
    }

    // MARK: - Interests Section

    private var interestsSection: some View {
        VStack(spacing: OuestTheme.Spacing.md) {
            sectionHeader(icon: "sparkles", title: "Travel Interests")

            LazyVGrid(columns: [
                GridItem(.flexible()),
                GridItem(.flexible()),
                GridItem(.flexible())
            ], spacing: OuestTheme.Spacing.sm) {
                ForEach(TravelInterest.allCases, id: \.self) { interest in
                    let isSelected = selectedInterests.contains(interest)

                    Button {
                        HapticFeedback.selection()
                        withAnimation(OuestTheme.Anim.quick) {
                            if isSelected {
                                selectedInterests.remove(interest)
                            } else {
                                selectedInterests.insert(interest)
                            }
                        }
                    } label: {
                        VStack(spacing: OuestTheme.Spacing.xs) {
                            Image(systemName: interest.icon)
                                .font(.title3)
                            Text(interest.label)
                                .font(OuestTheme.Typography.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, OuestTheme.Spacing.md)
                        .foregroundStyle(isSelected ? .white : interest.color)
                        .background(
                            isSelected
                            ? AnyShapeStyle(interest.color)
                            : AnyShapeStyle(interest.color.opacity(0.1))
                        )
                        .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Section Header

    private func sectionHeader(icon: String, title: String) -> some View {
        HStack(spacing: OuestTheme.Spacing.sm) {
            Image(systemName: icon)
                .foregroundStyle(OuestTheme.Colors.brand)
                .font(.subheadline)
            Text(title)
                .font(OuestTheme.Typography.sectionTitle)
            Spacer()
        }
    }

    // MARK: - Populate Form

    private func populateForm() {
        guard let profile = authViewModel.currentUser else { return }
        fullName = profile.fullName ?? ""
        handle = profile.handle ?? ""
        bio = profile.bio ?? ""
        nationality = profile.nationality ?? ""

        if let interests = profile.travelInterests {
            selectedInterests = Set(interests.compactMap { TravelInterest(rawValue: $0) })
        }
    }

    // MARK: - Load Photo

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        do {
            if let data = try await item.loadTransferable(type: Data.self) {
                avatarData = data
                if let uiImage = UIImage(data: data) {
                    avatarPreview = Image(uiImage: uiImage)
                }
            }
        } catch {
            errorMessage = "Failed to load image"
        }
    }

    // MARK: - Save Profile

    private func saveProfile() async {
        // Clear any previous errors so they don't linger across attempts.
        errorMessage = nil
        nameError = nil
        handleError = nil

        // 1. Client-side validation. Catch obvious mistakes before the round trip
        //    so the user sees the problem on the field they need to fix.
        let trimmedName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if trimmedName.isEmpty {
            nameError = "Name can't be empty."
            HapticFeedback.error()
            return
        }
        if !trimmedHandle.isEmpty,
           trimmedHandle.range(of: Self.handleRegex, options: .regularExpression) == nil {
            handleError = "Use 3–20 letters, numbers, or underscores."
            HapticFeedback.error()
            return
        }

        isSaving = true

        do {
            // Handle avatar changes
            var avatarUrl = authViewModel.currentUser?.avatarUrl
            if removeAvatar, let userId = authViewModel.currentUser?.id {
                try await StorageService.deleteProfileAvatar(userId: userId)
                avatarUrl = nil
            } else if let data = avatarData, let userId = authViewModel.currentUser?.id {
                avatarUrl = try await StorageService.uploadProfileAvatar(data: data, userId: userId)
            }

            var payload = UpdateProfilePayload(
                fullName: trimmedName,
                handle: trimmedHandle.isEmpty ? nil : trimmedHandle,
                bio: bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? nil
                    : bio.trimmingCharacters(in: .whitespacesAndNewlines),
                nationality: nationality.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? nil
                    : nationality.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                avatarUrl: avatarUrl,
                travelInterests: selectedInterests.map(\.rawValue)
            )
            if payload.handle == nil { payload.nullFields.append(.handle) }
            if payload.bio == nil { payload.nullFields.append(.bio) }
            if payload.nationality == nil { payload.nullFields.append(.nationality) }
            if payload.avatarUrl == nil { payload.nullFields.append(.avatarUrl) }

            try await authViewModel.updateProfile(payload)
            HapticFeedback.success()
            dismiss()
        } catch {
            // 2. Server-side error — map known patterns to the offending field
            //    so the user sees the red border + reason on the actual input.
            applySaveError(error)
            HapticFeedback.error()
        }

        isSaving = false
    }

    /// Inspect a save error and route it to the right field (or the generic
    /// error label) with a human-readable explanation.
    private func applySaveError(_ error: Error) {
        let desc = error.localizedDescription.lowercased()

        // Postgres unique_violation (code 23505) surfaces in localizedDescription
        // as "duplicate key value violates unique constraint …". The only column
        // a user can collide on via this form is `handle`, so any unique-violation
        // here is almost certainly the handle.
        if desc.contains("duplicate key") || desc.contains("unique constraint") {
            handleError = "That handle is already taken — try another."
            return
        }

        if desc.contains("offline") || desc.contains("internet")
            || desc.contains("network connection") {
            errorMessage = "No internet connection. Try again when you're online."
            return
        }

        // Fall back to the raw description so we still tell the user *something*
        // useful instead of silently failing.
        errorMessage = error.localizedDescription
    }
}

#Preview {
    EditProfileView()
        .environment(AuthViewModel())
}
