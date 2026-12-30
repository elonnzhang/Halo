import XCTest
import Foundation
@testable import HaloUI

@MainActor
final class Wave180FuzzyBoundaryRankingTests: XCTestCase {
    private func app(_ id: String, _ name: String) -> GridState.GridApp {
        GridState.GridApp(
            bundleID: id,
            name: name,
            url: URL(fileURLWithPath: "/Applications/\(name).app")
        )
    }

    // MARK: - Acronym-to-word boundaries ("VSCode", "SQLPro", "PDFKit")

    func test_acronymToWord_extractsInitialsAsTier3AndGrantsWordBoundaryBonus() throws {
        // Tier-3 exact acronym matches (860) via acronym-to-word boundary detection.
        let vcScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "vc", name: "VSCode", bundleID: "com.example.a")
        )
        let spScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "sp", name: "SQLPro", bundleID: "com.example.b")
        )
        let pkScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "pk", name: "PDFKit", bundleID: "com.example.c")
        )

        XCTAssertGreaterThanOrEqual(vcScore, 860)
        XCTAssertEqual(vcScore, 860)
        XCTAssertGreaterThanOrEqual(spScore, 860)
        XCTAssertEqual(spScore, 860)
        XCTAssertGreaterThanOrEqual(pkScore, 860)
        XCTAssertEqual(pkScore, 860)

        // Word-boundary substring bonus: "code" at offset 2 in "VSCode" gets +80 (712 >= 700),
        // strictly outranking mid-word "code" at offset 3 in "Barcode" (628).
        let vsCodeSubstr = try XCTUnwrap(
            GridState.fuzzyScore(query: "code", name: "VSCode", bundleID: "com.example.vscode")
        )
        let barcodeSubstr = try XCTUnwrap(
            GridState.fuzzyScore(query: "code", name: "Barcode", bundleID: "com.example.barcode")
        )
        XCTAssertGreaterThanOrEqual(vsCodeSubstr, 700)
        XCTAssertEqual(vsCodeSubstr, 640 + 80 - 2 * 4)
        XCTAssertEqual(barcodeSubstr, 640 - 3 * 4)
        XCTAssertGreaterThan(vsCodeSubstr, barcodeSubstr)

        // GridState end-to-end ordering places VSCode ahead of Barcode for "code".
        let state = GridState()
        state.apps = [
            app("com.example.barcode", "Barcode"),
            app("com.example.vscode", "VSCode"),
        ]
        state.searchQuery = "code"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.vscode", "com.example.barcode"])
    }

    // MARK: - Digit↔letter boundaries ("1Password", "1Password Mini", "iTerm2", "3DMark")

    func test_digitLetterBoundaries_extractInitialsAsTier3AndGrantWordBoundaryBonus() throws {
        // Tier-3 exact acronym matches (860) via digit↔letter boundaries.
        // Note: "1p" on "1Password" also satisfies Tier 2 prefix (943 >= 860), while
        // "10Password" ("1p"), "1Password Mini" ("1pm"), "iTerm2" ("it2"), and
        // "3DMark Pro" ("3dmp") are non-prefix queries exercising pure Tier-3 initials (860).
        let onePassScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "1p", name: "1Password", bundleID: "com.example.a")
        )
        let tenPassScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "1p", name: "10Password", bundleID: "com.example.a2")
        )
        let onePassMiniScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "1pm", name: "1Password Mini", bundleID: "com.example.b")
        )
        let iterm2Score = try XCTUnwrap(
            GridState.fuzzyScore(query: "it2", name: "iTerm2", bundleID: "com.example.c")
        )
        let threeDMarkScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "3dm", name: "3DMark", bundleID: "com.example.d")
        )
        let threeDMarkProScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "3dmp", name: "3DMark Pro", bundleID: "com.example.d2")
        )

        XCTAssertGreaterThanOrEqual(onePassScore, 860)
        XCTAssertEqual(tenPassScore, 860)
        XCTAssertEqual(onePassMiniScore, 860)
        XCTAssertEqual(iterm2Score, 860)
        XCTAssertGreaterThanOrEqual(threeDMarkScore, 860)
        XCTAssertEqual(threeDMarkProScore, 860)

        // Acronym prefix match: "1pm" on "1Password Mini Pro" (initials "1pmp") hits Tier 3 prefix (799).
        let onePassMiniProPrefix = try XCTUnwrap(
            GridState.fuzzyScore(query: "1pm", name: "1Password Mini Pro", bundleID: "com.example.b2")
        )
        XCTAssertEqual(onePassMiniProPrefix, 799)

        // Word-boundary substring bonus: "pass" at offset 1 in "1Password" gets +80 (716 >= 700),
        // strictly outranking mid-word "pass" at offset 2 in "Bypass" (632).
        let onePassSubstr = try XCTUnwrap(
            GridState.fuzzyScore(query: "pass", name: "1Password", bundleID: "com.example.onepass")
        )
        let bypassSubstr = try XCTUnwrap(
            GridState.fuzzyScore(query: "pass", name: "Bypass", bundleID: "com.example.bypass")
        )
        XCTAssertGreaterThanOrEqual(onePassSubstr, 700)
        XCTAssertEqual(onePassSubstr, 640 + 80 - 1 * 4)
        XCTAssertEqual(bypassSubstr, 640 - 2 * 4)
        XCTAssertGreaterThan(onePassSubstr, bypassSubstr)

        // Digit-to-letter + acronym-to-word combined: "mark" in "3DMark" gets +80 (712 >= 700).
        let markScore = try XCTUnwrap(
            GridState.fuzzyScore(query: "mark", name: "3DMark", bundleID: "com.example.d")
        )
        XCTAssertGreaterThanOrEqual(markScore, 700)
        XCTAssertEqual(markScore, 640 + 80 - 2 * 4)

        // GridState end-to-end ordering places 1Password ahead of Bypass for "pass".
        let state = GridState()
        state.apps = [
            app("com.example.bypass", "Bypass"),
            app("com.example.onepass", "1Password"),
        ]
        state.searchQuery = "pass"
        XCTAssertEqual(state.filteredApps.map(\.bundleID), ["com.example.onepass", "com.example.bypass"])
    }

    // MARK: - Non-regression: all-caps, consecutive digits, and Unicode/diacritics

    func test_nonRegression_allCapsConsecutiveDigitsAndUnicodeRemainIntact() throws {
        // 1. All-caps "OBS" extracts only "o" (not "obs"):
        //    - "bs" at offset 1 in "OBS" is mid-word (no +80 boundary bonus -> 636).
        let obsMid = try XCTUnwrap(
            GridState.fuzzyScore(query: "bs", name: "OBS", bundleID: "com.example.obs")
        )
        XCTAssertEqual(obsMid, 640 - 1 * 4)
        XCTAssertLessThan(obsMid, 700)

        //    - "OBS Studio" extracts "os" (Tier 3 exact 860), NOT "obss" (falls through to Tier 5 < 520).
        let obsStudioAcronym = try XCTUnwrap(
            GridState.fuzzyScore(query: "os", name: "OBS Studio", bundleID: "com.example.obsstudio")
        )
        let obsStudioNotAcronym = try XCTUnwrap(
            GridState.fuzzyScore(query: "obss", name: "OBS Studio", bundleID: "com.example.obsstudio")
        )
        XCTAssertEqual(obsStudioAcronym, 860)
        XCTAssertLessThan(obsStudioNotAcronym, 520)

        // 2. Consecutive digits "2048" extracts only "2" (not "2048"):
        //    - "048" at offset 1 in "2048" gets no +80 boundary bonus (636).
        let digitsMid = try XCTUnwrap(
            GridState.fuzzyScore(query: "048", name: "2048", bundleID: "com.example.game")
        )
        XCTAssertEqual(digitsMid, 640 - 1 * 4)
        XCTAssertLessThan(digitsMid, 700)

        //    - "2048 Pro" extracts "2p" (860), NOT "2048p" (Tier 5 < 520).
        let digitsProAcronym = try XCTUnwrap(
            GridState.fuzzyScore(query: "2p", name: "2048 Pro", bundleID: "com.example.gamepro")
        )
        let digitsProNotAcronym = try XCTUnwrap(
            GridState.fuzzyScore(query: "2048p", name: "2048 Pro", bundleID: "com.example.gamepro")
        )
        XCTAssertEqual(digitsProAcronym, 860)
        XCTAssertLessThan(digitsProNotAcronym, 520)

        // 3. Multi-char folding ("ß" -> "ss", "ﬁ" -> "fi") and accented characters keep exact boundary alignment.
        let strasseNotes = try XCTUnwrap(
            GridState.fuzzyScore(query: "Notes", name: "StraßeNotes", bundleID: "com.example.s1")
        )
        let strasseLower = try XCTUnwrap(
            GridState.fuzzyScore(query: "Notes", name: "Straßenotes", bundleID: "com.example.s2")
        )
        XCTAssertEqual(strasseNotes - strasseLower, 80)

        let strasseExact = try XCTUnwrap(
            GridState.fuzzyScore(query: "strasse", name: "Straße", bundleID: "com.example.s3")
        )
        XCTAssertEqual(strasseExact, 1200)

        let midLigature = try XCTUnwrap(
            GridState.fuzzyScore(query: "ile", name: "ﬁle", bundleID: "com.example.s4")
        )
        XCTAssertEqual(midLigature, 640 - 4)

        let cafeNotes = try XCTUnwrap(
            GridState.fuzzyScore(query: "cn", name: "Café Notes", bundleID: "com.example.s5")
        )
        XCTAssertEqual(cafeNotes, 860)

        let accentedAcronym = try XCTUnwrap(
            GridState.fuzzyScore(query: "pu", name: "PDFÜber", bundleID: "com.example.s6")
        )
        XCTAssertEqual(accentedAcronym, 860)
    }

    // MARK: - End-to-end AppPickerSearch.rank parity

    func test_appPickerSearchRank_parityForAcronymAndDigitBoundaries() {
        let onePassMini = app("com.agilebits.onepassword-mini", "1Password Mini")
        let onePass = app("com.agilebits.onepassword7", "1Password")
        let bypass = app("com.example.bypass", "Bypass")
        let vsCode = app("com.microsoft.VSCode", "VSCode")
        let voiceChat = app("com.example.voice", "Vortex Center")
        let barcode = app("com.example.barcode", "Barcode")

        // "1pm" -> 1Password Mini wins as topMatchID even when a decoy is running.
        let result1pm = AppPickerSearch.rank(
            apps: [bypass, onePass, onePassMini],
            query: "1pm",
            runningBundleIDs: [bypass.bundleID]
        )
        XCTAssertEqual(result1pm.topMatchID, onePassMini.bundleID)
        XCTAssertEqual(result1pm.installed.first?.bundleID, onePassMini.bundleID)

        // "vc" -> VSCode (Tier-3 exact acronym 860) outranks/ties properly and wins topMatchID
        // against non-acronym decoys; against running non-matching or lower-tier app, VSCode takes topMatchID.
        let videoCapture = app("com.example.vcap", "Avocado") // Tier 5 subsequence for "vc"
        let resultVc = AppPickerSearch.rank(
            apps: [videoCapture, barcode, vsCode],
            query: "vc",
            runningBundleIDs: [videoCapture.bundleID]
        )
        XCTAssertEqual(resultVc.topMatchID, vsCode.bundleID)
        XCTAssertTrue(resultVc.showsInstalledSectionFirst)
        XCTAssertEqual(resultVc.installed.map(\.bundleID), [vsCode.bundleID])
        XCTAssertEqual(resultVc.running.map(\.bundleID), [videoCapture.bundleID])

        // Also check VSCode matches Tier 3 identically to a space-separated acronym ("Vortex Center").
        XCTAssertEqual(
            GridState.fuzzyScore(query: "vc", app: vsCode),
            GridState.fuzzyScore(query: "vc", app: voiceChat)
        )

        // "pass" -> 1Password (word-boundary Tier 4 = 716) outranks running mid-word Bypass (632).
        let resultPass = AppPickerSearch.rank(
            apps: [bypass, onePass],
            query: "pass",
            runningBundleIDs: [bypass.bundleID]
        )
        XCTAssertEqual(resultPass.topMatchID, onePass.bundleID)
        XCTAssertTrue(resultPass.showsInstalledSectionFirst)
        XCTAssertEqual(resultPass.installed.map(\.bundleID), [onePass.bundleID])
        XCTAssertEqual(resultPass.running.map(\.bundleID), [bypass.bundleID])
    }
}
