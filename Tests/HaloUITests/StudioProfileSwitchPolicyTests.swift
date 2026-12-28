import XCTest
@testable import HaloUI

final class StudioProfileSwitchPolicyTests: XCTestCase {
    // MARK: - canSelectProfile(isSaving:isPresentingModalPanel:)

    func test_canSelectProfile_exhaustiveTruthTable() {
        let cases: [(isSaving: Bool, isPresentingModalPanel: Bool, expected: Bool)] = [
            (false, false, true),
            (true, false, false),
            (false, true, false),
            (true, true, false),
        ]

        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.canSelectProfile(
                    isSaving: entry.isSaving,
                    isPresentingModalPanel: entry.isPresentingModalPanel
                ),
                entry.expected,
                "canSelectProfile(isSaving: \(entry.isSaving), isPresentingModalPanel: \(entry.isPresentingModalPanel))"
            )
        }
    }

    // MARK: - shouldShowEditedPill(isLoading:isDraftModified:)

    func test_shouldShowEditedPill_exhaustiveTruthTable() {
        let cases: [(isLoading: Bool, isDraftModified: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, true),
            (true, false, false),
            (true, true, false),
        ]

        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.shouldShowEditedPill(
                    isLoading: entry.isLoading,
                    isDraftModified: entry.isDraftModified
                ),
                entry.expected,
                "shouldShowEditedPill(isLoading: \(entry.isLoading), isDraftModified: \(entry.isDraftModified))"
            )
        }
    }

    // MARK: - shouldPreserveDraftThemeArtworkOnClose(isLoading:isProfileLoaded:)

    func test_shouldPreserveDraftThemeArtworkOnClose_exhaustiveTruthTable() {
        let cases: [(isLoading: Bool, isProfileLoaded: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, true),
            (true, false, false),
            (true, true, false),
        ]

        for entry in cases {
            XCTAssertEqual(
                StudioWindowLifecyclePolicy.shouldPreserveDraftThemeArtworkOnClose(
                    isLoading: entry.isLoading,
                    isProfileLoaded: entry.isProfileLoaded
                ),
                entry.expected,
                "shouldPreserveDraftThemeArtworkOnClose(isLoading: \(entry.isLoading), isProfileLoaded: \(entry.isProfileLoaded))"
            )
        }
    }
}
