import SwiftUI
import PhotosUI
import Supabase

struct OnboardingView: View {
    @Environment(AuthViewModel.self) private var authViewModel

    // MARK: - Step State

    @State private var currentStep = 0

    // MARK: - Profile State

    @State private var fullName = ""
    @State private var handle = ""
    @State private var nationality = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarPreview: Image?
    @State private var avatarData: Data?

    @State private var bio = ""

    // MARK: - Interests State

    @State private var selectedInterests: Set<TravelInterest> = []

    // MARK: - UI State

    @State private var isSaving = false
    @State private var isCheckingHandle = false
    @State private var appeared = false
    /// Surface for handle-collision + server errors so saveAndFinish can
    /// refuse to advance without silently losing the user's data.
    @State private var onboardingError: String?
    /// Shown under the username field rather than at the foot of the screen.
    @State private var handleError: String?

    private let totalSteps = 5
    private static let bioMaxLength = 300
    private static let handleTaken = "That username is taken. Try another."

    private var setup: ProfileSetup {
        ProfileSetup(
            name: fullName,
            handle: handle,
            interestCount: selectedInterests.count
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if currentStep == 2 || currentStep == 3 {
                    Button("Back") {
                        withAnimation(OuestTheme.Anim.smooth) { currentStep -= 1 }
                    }
                }
                Spacer()
                // Nothing here can be skipped, so there has to be a way out.
                if currentStep < 4 {
                    Button("Sign out") {
                        Task { await authViewModel.signOut() }
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(OuestTheme.Colors.textSecondary)
            .frame(minHeight: 44)
            .padding(.horizontal, OuestTheme.Spacing.xxl)

            // One step at a time, not a swipeable pager: a swipe would get
            // past a step that isn't filled in.
            Group {
                switch currentStep {
                case 0: welcomeStep
                case 1: profileStep
                case 2: aboutStep
                case 3: interestsStep
                default: completionStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let onboardingError {
                Text(onboardingError)
                    .font(.caption)
                    .foregroundStyle(OuestTheme.Colors.error)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, OuestTheme.Spacing.xxl)
                    .padding(.bottom, OuestTheme.Spacing.sm)
            }

            pageIndicator
                .padding(.bottom, OuestTheme.Spacing.xxl)
        }
        .onChange(of: selectedPhoto) { _, newItem in
            Task { await loadPhoto(newItem) }
        }
        .onAppear {
            // Returning user with an incomplete profile: skip the welcome and
            // pre-fill what they already have.
            if let profile = authViewModel.currentUser {
                if fullName.isEmpty { fullName = profile.fullName ?? "" }
                if handle.isEmpty { handle = profile.handle ?? "" }
                if nationality.isEmpty { nationality = profile.nationality ?? "" }
                if bio.isEmpty { bio = profile.bio ?? "" }
                if selectedInterests.isEmpty {
                    selectedInterests = Set((profile.travelInterests ?? []).compactMap(TravelInterest.init(rawValue:)))
                }
            }
            withAnimation(OuestTheme.Anim.smooth) {
                appeared = true
            }
        }
    }

    /// Says what is still needed, so a disabled button is never a mystery.
    @ViewBuilder
    private func stillNeeded(_ step: ProfileSetup.Step) -> some View {
        let missing = setup.missing(step)
        if !missing.isEmpty {
            Text("Still needed: \(missing.joined(separator: ", "))")
                .font(OuestTheme.Typography.caption)
                .foregroundStyle(OuestTheme.Colors.textSecondary)
                .multilineTextAlignment(.center)
        }
    }

    /// Continue, pinned to the foot of the step so it stays put when the
    /// "Still needed" line above it comes and goes.
    private func stepFooter(
        requires step: ProfileSetup.Step? = nil,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isComplete = step.map { setup.missing($0).isEmpty } ?? true
        return VStack(spacing: OuestTheme.Spacing.md) {
            if let step { stillNeeded(step) }
            OuestButton(title: "Continue", isLoading: isLoading, action: action)
                .disabled(!isComplete)
                .opacity(isComplete ? 1 : 0.45)
        }
        .padding(.horizontal, OuestTheme.Spacing.xxl)
        .padding(.vertical, OuestTheme.Spacing.lg)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    // MARK: - Step 0: Welcome

    private var welcomeStep: some View {
        VStack(spacing: OuestTheme.Spacing.xxxl) {
            Spacer()

            Image("OuestLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 120, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.xl))
                .bouncyAppear(isVisible: appeared, delay: 0)

            VStack(spacing: OuestTheme.Spacing.sm) {
                Text("Welcome to Ouest")
                    .font(OuestTheme.Typography.heroTitle)
                    .multilineTextAlignment(.center)

                Text("Let's set up your profile so your travel crew can find you")
                    .font(.subheadline)
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .fadeSlideIn(isVisible: appeared, delay: 0.15)

            OuestButton(title: "Let's Go") {
                HapticFeedback.light()
                withAnimation { currentStep = 1 }
            }
            .fadeSlideIn(isVisible: appeared, delay: 0.3)

            Spacer()
        }
        .padding(.horizontal, OuestTheme.Spacing.xxl)
    }

    // MARK: - Step 1: Profile Info

    private var profileStep: some View {
        ScrollView {
            VStack(spacing: OuestTheme.Spacing.xxl) {
                VStack(spacing: OuestTheme.Spacing.sm) {
                    Text("Your Profile")
                        .font(OuestTheme.Typography.screenTitle)

                    Text("A profile picture is optional")
                        .font(.subheadline)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)
                }
                .padding(.top, OuestTheme.Spacing.xxxl)

                // Avatar picker
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    ZStack(alignment: .bottomTrailing) {
                        if let avatarPreview {
                            avatarPreview
                                .resizable()
                                .scaledToFill()
                                .frame(width: 100, height: 100)
                                .clipShape(Circle())
                        } else {
                            AvatarView(url: authViewModel.currentUser?.avatarUrl, size: 100)
                        }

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

                if avatarPreview != nil {
                    Button(role: .destructive) {
                        HapticFeedback.selection()
                        withAnimation(OuestTheme.Anim.quick) {
                            avatarPreview = nil
                            avatarData = nil
                            selectedPhoto = nil
                        }
                    } label: {
                        Label("Remove Photo", systemImage: "trash")
                            .font(OuestTheme.Typography.caption)
                    }
                }

                VStack(spacing: OuestTheme.Spacing.md) {
                    // Full name field
                    OuestTextField(text: $fullName, placeholder: "Display name")
                        .textInputAutocapitalization(.words)

                    // Handle field
                    OuestTextField(text: $handle, placeholder: "username", hasError: handleError != nil, prefix: "@")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: handle) { handleError = nil }

                    if let handleError {
                        Text(handleError)
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.errorInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, OuestTheme.Spacing.xxl)
            .padding(.bottom, OuestTheme.Spacing.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            stepFooter(requires: .identity, isLoading: isCheckingHandle) {
                Task { await leaveProfileStep() }
            }
        }
    }

    // MARK: - Step 2: Passport and bio

    private var aboutStep: some View {
        ScrollView {
            VStack(spacing: OuestTheme.Spacing.xxl) {
                VStack(spacing: OuestTheme.Spacing.sm) {
                    Text("About you")
                        .font(OuestTheme.Typography.screenTitle)
                    Text("Both are optional. You can add them later.")
                        .font(.subheadline)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, OuestTheme.Spacing.xl)

                VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
                    fieldLabel("Passport country")
                    NationalityPickerField(selectedCode: $nationality)
                    Text("Used to check visa and entry rules for your trips.")
                        .font(OuestTheme.Typography.caption)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: OuestTheme.Spacing.sm) {
                    fieldLabel("Bio")
                        .accessibilityHidden(true)
                    TextField("A line or two about how you travel", text: $bio, axis: .vertical)
                        .lineLimit(3...6)
                        .padding(OuestTheme.Spacing.md)
                        .background(OuestTheme.Colors.surfaceSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.sm))
                        .accessibilityLabel("Bio")
                        .onChange(of: bio) { _, value in
                            if value.count > Self.bioMaxLength {
                                bio = String(value.prefix(Self.bioMaxLength))
                            }
                        }
                }
            }
            .padding(.horizontal, OuestTheme.Spacing.xxl)
            .padding(.bottom, OuestTheme.Spacing.xxl)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            stepFooter {
                withAnimation { currentStep = 3 }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(OuestTheme.Typography.body)
            .fontWeight(.semibold)
            .foregroundStyle(OuestTheme.Colors.textPrimary)
    }

    // MARK: - Step 3: Travel Interests

    private var interestsStep: some View {
        ScrollView {
            VStack(spacing: OuestTheme.Spacing.xxl) {
                VStack(spacing: OuestTheme.Spacing.sm) {
                    Text("Travel Interests")
                        .font(OuestTheme.Typography.screenTitle)

                    Text("These shape your AI itineraries and place ideas. Pick at least one.")
                        .font(.subheadline)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, OuestTheme.Spacing.xxxl)

                LazyVGrid(columns: [
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible()),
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
                                    .foregroundStyle(isSelected ? OuestTheme.Colors.textInverse : interest.color)
                                Text(interest.label)
                                    .font(OuestTheme.Typography.caption)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, OuestTheme.Spacing.md)
                            .foregroundStyle(isSelected ? OuestTheme.Colors.textInverse : OuestTheme.Colors.textPrimary)
                            .background(
                                isSelected
                                    ? AnyShapeStyle(OuestTheme.Colors.brandFill)
                                    : AnyShapeStyle(interest.color.opacity(0.1))
                            )
                            .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.md))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, OuestTheme.Spacing.xxl)
            .padding(.bottom, OuestTheme.Spacing.xxl)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            stepFooter(requires: .interests, isLoading: isSaving) {
                Task { await saveAndFinish() }
            }
        }
    }

    // MARK: - Step 4: Completion

    private var completionStep: some View {
        VStack(spacing: OuestTheme.Spacing.xxxl) {
            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: OuestTheme.Icon.hero))
                .foregroundStyle(OuestTheme.Colors.success)

            VStack(spacing: OuestTheme.Spacing.sm) {
                Text("You're all set")
                    .font(OuestTheme.Typography.heroTitle)

                Text("Time to plan your first adventure")
                    .font(.subheadline)
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
            }

            OuestButton(title: "Start Exploring") {
                HapticFeedback.success()
                authViewModel.completeOnboarding()
            }

            Spacer()
        }
        .padding(.horizontal, OuestTheme.Spacing.xxl)
    }

    // MARK: - Page Indicator

    private var pageIndicator: some View {
        HStack(spacing: OuestTheme.Spacing.sm) {
            ForEach(0..<totalSteps, id: \.self) { index in
                Circle()
                    .fill(
                        index == currentStep
                            ? OuestTheme.Colors.brand
                            : OuestTheme.Colors.surfaceTertiary
                    )
                    .frame(width: 8, height: 8)
                    .scaleEffect(index == currentStep ? 1.2 : 1.0)
                    .animation(OuestTheme.Anim.quick, value: currentStep)
            }
        }
    }

    // MARK: - Photo Loading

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
            onboardingError = "Couldn't read that photo. Try another."
        }
    }

    // MARK: - Username Check

    /// Catch a taken username here, not two screens later when it's saved.
    private func leaveProfileStep() async {
        isCheckingHandle = true
        defer { isCheckingHandle = false }
        onboardingError = nil

        let checked = handle
        // If the check itself fails (offline, say) carry on: the save still
        // refuses a duplicate.
        let isAvailable = (try? await TripService.isHandleAvailable(setup.cleanHandle)) ?? true
        // Edited while we were checking, so the answer is about an old name.
        guard handle == checked else { return }

        if isAvailable {
            withAnimation { currentStep = 2 }
        } else {
            handleError = Self.handleTaken
            HapticFeedback.error()
        }
    }

    // MARK: - Save & Finish

    private func saveAndFinish() async {
        guard let unfinished = ProfileSetup.Step.allCases.first(where: { !setup.missing($0).isEmpty }) else {
            await save()
            return
        }
        withAnimation { currentStep = unfinished.rawValue }
    }

    private func save() async {
        isSaving = true
        onboardingError = nil
        defer { isSaving = false }

        do {
            // Use session user ID directly — currentUser may be nil for new signups
            // because the DB trigger that creates the profile row hasn't fired yet.
            let userId = try await SupabaseManager.client.auth.session.user.id

            // Upload avatar if selected
            var avatarUrl: String?
            if let data = avatarData {
                avatarUrl = try await StorageService.uploadProfileAvatar(
                    data: data, userId: userId
                )
            }

            let trimmedName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedHandle = setup.cleanHandle
            let trimmedNationality = nationality.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

            let payload = UpdateProfilePayload(
                fullName: trimmedName,
                handle: trimmedHandle,
                bio: bio.isEmpty ? nil : bio.trimmingCharacters(in: .whitespacesAndNewlines),
                nationality: trimmedNationality.isEmpty ? nil : trimmedNationality,
                avatarUrl: avatarUrl,
                travelInterests: selectedInterests.map(\.rawValue)
            )

            // Update profile directly — don't go through authViewModel.updateProfile()
            // which guards on currentUser?.id and would silently fail.
            let updated: Profile = try await SupabaseManager.client
                .from("profiles")
                .update(payload)
                .eq("id", value: userId)
                .select()
                .single()
                .execute()
                .value
            authViewModel.currentUser = updated
            HapticFeedback.success()
            withAnimation { currentStep = 4 }
        } catch {
            // Postgres 23505 unique_violation surfaces as 'duplicate key' /
            // 'unique constraint' in localizedDescription — the only unique
            // column the user can collide on from this form is `handle`.
            // Same detection style as EditProfileView.applySaveError.
            let desc = error.localizedDescription.lowercased()
            let isHandleTaken = desc.contains("duplicate key")
                || desc.contains("unique constraint")
            if isHandleTaken {
                handleError = Self.handleTaken
            } else {
                onboardingError = error.localizedDescription
            }
            HapticFeedback.error()
            withAnimation { currentStep = 1 }
        }
    }
}

/// What sign-up insists on. Photo, passport country and bio are optional.
struct ProfileSetup {
    enum Step: Int, CaseIterable {
        // Raw values are the screen numbers; screen 2 has only optional fields.
        case identity = 1, interests = 3
    }

    var name = ""
    var handle = ""
    var interestCount = 0

    /// Matches the rule in EditProfileView and the Supabase handle trigger.
    private static let handleRegex = #"^[a-z0-9_]{3,20}$"#

    /// The handle as it is stored.
    var cleanHandle: String {
        handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func missing(_ step: Step) -> [String] {
        func blank(_ text: String) -> Bool {
            text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let checks: [(Bool, String)] = switch step {
        case .identity: [
            (!blank(name), "display name"),
            (cleanHandle.range(of: Self.handleRegex, options: .regularExpression) != nil,
             "username of 3 to 20 letters, numbers or _"),
        ]
        case .interests: [(interestCount > 0, "at least one interest")]
        }
        return checks.filter { !$0.0 }.map(\.1)
    }
}

#Preview {
    OnboardingView()
        .environment(AuthViewModel())
}
