import Testing
@testable import Ouest

@Suite("Trip gradients")
struct TripGradientTests {

    /// Fixed expected values, because a per-launch seed (what `hashValue` has)
    /// can't be caught by comparing two calls inside the same process.
    @Test("A destination keeps its colours between launches", arguments: [
        ("Barcelona, Spain", 7), ("Kyoto, Japan", 5), ("", 5),
    ])
    func stableIndex(destination: String, expected: Int) {
        #expect(OuestTheme.Colors.tripGradientIndex(for: destination) == expected)
    }
}
