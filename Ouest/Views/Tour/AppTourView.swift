import SwiftUI

/// Three cards on what Ouest does; the checklist on Home teaches the rest. Shown once after sign-up, can be
/// skipped, and can be replayed from Settings.
struct AppTourView: View {
    /// Set when a new account finishes its profile.
    static let pendingKey = "pendingAppTour"

    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private let pages: [(symbol: String, title: String, message: String)] = [
        ("person.2.fill", "Plan it together",
         "Start a trip and invite your crew with a link or code. Everyone works from the same plan."),
        ("sparkles", "Build your days",
         "Let AI draft an itinerary, import one from a link or PDF, or add places yourself. See it all on a map."),
        ("creditcard.fill", "Split the costs",
         "Log what you spend in any currency, split it with the group and see who owes what."),
    ]

    var body: some View {
        VStack(spacing: OuestTheme.Spacing.lg) {
            HStack {
                Text("Step \(page + 1) of \(pages.count)")
                    .font(OuestTheme.Typography.caption)
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                Spacer()
                Button("Skip") { dismiss() }
                    .foregroundStyle(OuestTheme.Colors.textSecondary)
                    .frame(minWidth: 44, minHeight: 44)
            }

            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { index in
                    ScrollView {
                        VStack(spacing: OuestTheme.Spacing.xl) {
                            Image(systemName: pages[index].symbol)
                                .font(.system(size: OuestTheme.Icon.hero))
                                .foregroundStyle(OuestTheme.Colors.brandInk)
                                .frame(width: 128, height: 128)
                                .background(OuestTheme.Colors.brandLight, in: Circle())
                                .accessibilityHidden(true)
                            Text(pages[index].title)
                                .font(OuestTheme.Typography.screenTitle)
                            Text(pages[index].message)
                                .font(OuestTheme.Typography.body)
                                .foregroundStyle(OuestTheme.Colors.textSecondary)
                        }
                        .multilineTextAlignment(.center)
                        .padding(.top, OuestTheme.Spacing.xxxl)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            OuestButton(title: page == pages.count - 1 ? "Get started" : "Next") {
                if page == pages.count - 1 {
                    dismiss()
                } else {
                    withAnimation(OuestTheme.Anim.smooth) { page += 1 }
                }
            }
        }
        .padding(OuestTheme.Spacing.xxl)
    }
}

#Preview {
    AppTourView()
}
