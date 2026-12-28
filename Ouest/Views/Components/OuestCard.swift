import SwiftUI

struct OuestCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(OuestTheme.Spacing.lg)
            .background(OuestTheme.Colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: OuestTheme.Radius.lg))
            .ouestElevation(.md)
    }
}

#Preview {
    OuestCard {
        VStack(alignment: .leading, spacing: 8) {
            Text("Trip to Tokyo")
                .font(.headline)
            Text("March 15 - March 25")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
    .padding()
}

#Preview("Dark") {
    OuestCard {
        VStack(alignment: .leading, spacing: 8) {
            Text("Trip to Tokyo")
                .font(.headline)
            Text("March 15 - March 25")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
    .padding()
    .preferredColorScheme(.dark)
}

// MARK: - Bounded fill

extension View {
    /// Fills a full-width box of a fixed height and crops the overflow.
    /// `.frame(maxWidth: .infinity)` alone is not enough: it lets a wide
    /// `.scaledToFill()` photo grow the frame and stretch the whole screen.
    /// Laying the content over `Color.clear` keeps it out of layout.
    func boundedFill(height: CGFloat) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay { self }
            .clipped()
    }
}
