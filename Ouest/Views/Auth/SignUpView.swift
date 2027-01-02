import SwiftUI

struct SignUpView: View {
    @Environment(AuthViewModel.self) private var authViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var fullName = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""

    @State private var isResending = false
    /// Counts sends, so each one restarts the wait before the next.
    @State private var resendCount = 0
    @State private var canResend = false

    private var passwordsMatch: Bool {
        !password.isEmpty && password == confirmPassword
    }

    /// Same minimum as NewPasswordView.
    private var isPasswordLongEnough: Bool { password.count >= 8 }

    private var canSubmit: Bool {
        passwordsMatch && isPasswordLongEnough && !email.isEmpty && !fullName.isEmpty
    }

    var body: some View {
        Group {
            if authViewModel.needsEmailConfirmation {
                emailConfirmationView
            } else {
                signUpFormView
            }
        }
        .navigationBarBackButtonHidden(false)
    }

    // MARK: - Sign Up Form

    private var signUpFormView: some View {
        ScrollView {
            VStack(spacing: 32) {
                VStack(spacing: 8) {
                    Text("Create Account")
                        .font(.title)
                        .fontWeight(.bold)

                    Text("Start planning your next adventure")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 24)

                VStack(spacing: 16) {
                    OuestTextField(text: $fullName, placeholder: "Full Name")
                        .textInputAutocapitalization(.words)

                    OuestTextField(
                        text: $email,
                        placeholder: "Email",
                        keyboardType: .emailAddress
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    OuestTextField(
                        text: $password,
                        placeholder: "Password",
                        isSecure: true
                    )

                    Label {
                        Text("At least 8 characters")
                    } icon: {
                        Image(systemName: isPasswordLongEnough ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isPasswordLongEnough ? OuestTheme.Colors.success : OuestTheme.Colors.textSecondary)
                    }
                    .font(OuestTheme.Typography.caption)
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityValue(isPasswordLongEnough ? "Done" : "Not done")

                    OuestTextField(
                        text: $confirmPassword,
                        placeholder: "Confirm Password",
                        isSecure: true
                    )

                    if !confirmPassword.isEmpty && !passwordsMatch {
                        Text("Passwords don't match")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if let error = authViewModel.errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                }

                OuestButton(
                    title: "Create Account",
                    isLoading: authViewModel.isLoading
                ) {
                    guard canSubmit else { return }
                    Task {
                        await authViewModel.signUp(
                            email: email,
                            password: password,
                            fullName: fullName
                        )
                    }
                }
                .disabled(!canSubmit)
                .opacity(canSubmit ? 1 : 0.45)

                Text("By continuing, you agree to Ouest's [Terms of Use](https://links.ouest.travel/terms) and [Privacy Policy](https://links.ouest.travel/privacy).")
                    .font(OuestTheme.Typography.caption)
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                    .tint(OuestTheme.Colors.brandInk)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Email Confirmation

    private var emailConfirmationView: some View {
        ScrollView {
            VStack(spacing: OuestTheme.Spacing.xxl) {
                Image(systemName: "envelope.badge.fill")
                    .font(.system(size: OuestTheme.Icon.hero))
                    .foregroundStyle(OuestTheme.Colors.brandInk)
                    .accessibilityHidden(true)

                VStack(spacing: OuestTheme.Spacing.sm) {
                    Text("Check your email")
                        .font(OuestTheme.Typography.screenTitle)

                    Text("We sent a link to **\(email)**. Open it on this phone and you'll be signed in.")
                        .font(OuestTheme.Typography.body)
                        .foregroundStyle(OuestTheme.Colors.textSecondary)
                }

                VStack(spacing: OuestTheme.Spacing.md) {
                    OuestButton(
                        title: resendCount > 0 && !canResend ? "Email sent" : "Resend email",
                        style: .secondary,
                        isLoading: isResending
                    ) {
                        Task { await resend() }
                    }
                    .disabled(!canResend)
                    .opacity(canResend ? 1 : 0.45)

                    if let error = authViewModel.errorMessage {
                        Text(error)
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.errorInk)
                    } else {
                        Text("Can't see it? Check your spam folder, or resend after a minute.")
                            .font(OuestTheme.Typography.caption)
                            .foregroundStyle(OuestTheme.Colors.textSecondary)
                    }

                    Button("Use a different email") {
                        authViewModel.errorMessage = nil
                        authViewModel.needsEmailConfirmation = false
                    }
                    .foregroundStyle(OuestTheme.Colors.brandInk)
                    .frame(minHeight: 44)

                    Button("Already confirmed? Sign in") {
                        authViewModel.errorMessage = nil
                        authViewModel.needsEmailConfirmation = false
                        dismiss()
                    }
                    .foregroundStyle(OuestTheme.Colors.brandInk)
                    .frame(minHeight: 44)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, OuestTheme.Spacing.xxl)
            .padding(.vertical, OuestTheme.Spacing.xxxl)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
        .task(id: resendCount) {
            // Supabase refuses a second email to the same address within a minute.
            canResend = false
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { canResend = true }
        }
    }

    private func resend() async {
        isResending = true
        defer { isResending = false }
        if await authViewModel.resendConfirmation(email: email) {
            resendCount += 1
        } else {
            HapticFeedback.error()
        }
    }
}

#Preview {
    NavigationStack {
        SignUpView()
            .environment(AuthViewModel())
    }
}
