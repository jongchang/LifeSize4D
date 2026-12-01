import Foundation

// Rebuilding the original / revision state from a saved layout (issue #11, Packages/SpaceModel LayoutDocument).
// Uses only the public operations of PlacementComparison, so its invariants stay in Placement.swift.

extension PlacementComparison {
    /// Returns a comparison with `original` and `revision` saved and `shown` on screen, for the window values
    /// `current`. An unsaved edit (`shown` nil) whose values equal the last saved variant reads as that variant,
    /// as it would after editing back to the same values.
    public static func restored(original: PlacementPose?, revision: PlacementPose?, shown: PlacementVariant?,
                                current: PlacementPose) -> PlacementComparison {
        var comparison = PlacementComparison()
        if let original { comparison.save(original, as: .original) }
        if let revision { comparison.save(revision, as: .revision) }
        // After the saves the revision (or the only saved variant) is shown; switch back when the original was.
        if shown == .original, comparison.shown == .revision { _ = comparison.toggle() }
        comparison.noteEdited(current)
        return comparison
    }
}
