import XCTest
import HaloCore

final class Wave185StudioChangesTests: XCTestCase {
    func testReplacingAppNamesHandlesUnicodeCaseFolding() throws {
        // German sharp s: "Straße" <-> "STRASSE" / "strasse"
        let strasseApp = AppRef(bundleID: "org.example.strasse", name: "Straße")
        let strasseReq = try StudioRequest(
            text: "Tint STRASSE red and strasse blue",
            theme: .init(),
            locked: [],
            apps: [strasseApp]
        )
        XCTAssertTrue(
            strasseReq.prompt.contains("User request: Tint slot-0 red and slot-0 blue"),
            "Unexpected prompt: \(strasseReq.prompt)"
        )
        XCTAssertFalse(strasseReq.prompt.contains("STRASSE"))
        XCTAssertFalse(strasseReq.prompt.contains("strasse"))

        // Ligature fi: "Figma" <-> "ﬁgma" (\u{FB01}gma)
        let figmaApp = AppRef(bundleID: "com.figma.Desktop", name: "Figma")
        let figmaReq = try StudioRequest(
            text: "Make \u{FB01}gma purple",
            theme: .init(),
            locked: [],
            apps: [figmaApp]
        )
        XCTAssertTrue(
            figmaReq.prompt.contains("User request: Make slot-0 purple"),
            "Unexpected prompt: \(figmaReq.prompt)"
        )
        XCTAssertFalse(figmaReq.prompt.contains("\u{FB01}gma"))

        // Kelvin sign: "Keynote" <-> "Keynote" (\u{212A}eynote)
        let keynoteApp = AppRef(bundleID: "com.apple.iWork.Keynote", name: "Keynote")
        let keynoteReq = try StudioRequest(
            text: "Highlight \u{212A}eynote gold",
            theme: .init(),
            locked: [],
            apps: [keynoteApp]
        )
        XCTAssertTrue(
            keynoteReq.prompt.contains("User request: Highlight slot-0 gold"),
            "Unexpected prompt: \(keynoteReq.prompt)"
        )
        XCTAssertFalse(keynoteReq.prompt.contains("\u{212A}eynote"))

        // Dotted I: U+0130 ("İ") case-folds to "i\u{0307}" in Unicode/ICU default case folding.
        let dottedInfoApp = AppRef(bundleID: "org.example.info", name: "\u{0130}nfo")
        let dottedInfoReq = try StudioRequest(
            text: "Style i\u{0307}nfo green and I\u{0307}nfo blue",
            theme: .init(),
            locked: [],
            apps: [dottedInfoApp]
        )
        XCTAssertTrue(
            dottedInfoReq.prompt.contains("User request: Style slot-0 green and slot-0 blue"),
            "Unexpected prompt: \(dottedInfoReq.prompt)"
        )
        XCTAssertFalse(dottedInfoReq.prompt.contains("i\u{0307}nfo"))
        XCTAssertFalse(dottedInfoReq.prompt.contains("I\u{0307}nfo"))

        // Long s: "Safari" <-> "ſafari" (\u{017F}afari)
        let safariApp = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let longSReq = try StudioRequest(
            text: "Color \u{017F}afari cyan",
            theme: .init(),
            locked: [],
            apps: [safariApp]
        )
        XCTAssertTrue(
            longSReq.prompt.contains("User request: Color slot-0 cyan"),
            "Unexpected prompt: \(longSReq.prompt)"
        )
        XCTAssertFalse(longSReq.prompt.contains("\u{017F}afari"))

        // Greek final/medial sigma: "ΑΒΣ" <-> "αβς" and "ΣΑΒ" <-> "ςαβ"
        let greekUpperApp = AppRef(bundleID: "org.example.greek.upper", name: "ΑΒΣ")
        let greekUpperReq = try StudioRequest(
            text: "Color αβς teal",
            theme: .init(),
            locked: [],
            apps: [greekUpperApp]
        )
        XCTAssertTrue(
            greekUpperReq.prompt.contains("User request: Color slot-0 teal"),
            "Unexpected prompt: \(greekUpperReq.prompt)"
        )
        XCTAssertFalse(greekUpperReq.prompt.contains("αβς"))

        let greekLowerApp = AppRef(bundleID: "org.example.greek.lower", name: "αβς")
        let greekLowerReq = try StudioRequest(
            text: "Color ΑΒΣ amber",
            theme: .init(),
            locked: [],
            apps: [greekLowerApp]
        )
        XCTAssertTrue(
            greekLowerReq.prompt.contains("User request: Color slot-0 amber"),
            "Unexpected prompt: \(greekLowerReq.prompt)"
        )
        XCTAssertFalse(greekLowerReq.prompt.contains("ΑΒΣ"))

        let greekInitialSigmaApp = AppRef(bundleID: "org.example.greek.sigma", name: "ΣΑΒ")
        let greekInitialSigmaReq = try StudioRequest(
            text: "Color ςαβ coral",
            theme: .init(),
            locked: [],
            apps: [greekInitialSigmaApp]
        )
        XCTAssertTrue(
            greekInitialSigmaReq.prompt.contains("User request: Color slot-0 coral"),
            "Unexpected prompt: \(greekInitialSigmaReq.prompt)"
        )
        XCTAssertFalse(greekInitialSigmaReq.prompt.contains("ςαβ"))
    }

    func testReplacingAppNamesPreservesCaptureGroupIndicesWithRegexMetacharacters() throws {
        let notesBeta = AppRef(bundleID: "org.example.notesbeta", name: "Notes (Beta)")
        let cppBuilder = AppRef(bundleID: "org.example.cpp", name: "C++ Builder")
        let appBracket = AppRef(bundleID: "org.example.app2", name: "App [2]")
        let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")

        let request = try StudioRequest(
            text: "Tint Notes (Beta) blue, C++ Builder green, App [2] gold, and Safari red",
            theme: .init(),
            locked: [],
            apps: [notesBeta, cppBuilder, appBracket, safari]
        )
        XCTAssertTrue(
            request.prompt.contains("User request: Tint slot-0 blue, slot-1 green, slot-2 gold, and slot-3 red"),
            "Unexpected prompt: \(request.prompt)"
        )
        XCTAssertFalse(request.prompt.contains("Notes (Beta)"))
        XCTAssertFalse(request.prompt.contains("C++ Builder"))
        XCTAssertFalse(request.prompt.contains("App [2]"))
        XCTAssertFalse(request.prompt.contains("Safari"))
    }

    func testReplacingAppNamesPreservesOrderingDuplicateAndWordBoundaryInvariants() throws {
        // Longest name wins over prefix regardless of slot order.
        let vs = AppRef(bundleID: "com.microsoft.VisualStudio", name: "Visual Studio")
        let vscode = AppRef(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")
        let prefixReq = try StudioRequest(
            text: "Make Visual Studio Code blue and Visual Studio purple",
            theme: .init(),
            locked: [],
            apps: [vs, vscode]
        )
        XCTAssertTrue(
            prefixReq.prompt.contains("User request: Make slot-1 blue and slot-0 purple"),
            "Unexpected prompt: \(prefixReq.prompt)"
        )
        XCTAssertFalse(prefixReq.prompt.contains("Visual Studio"))

        // Duplicate names (including case variants) resolve to the lowest slot index.
        let firstMail = AppRef(bundleID: "com.apple.mail", name: "Mail")
        let secondMail = AppRef(bundleID: "org.example.mail", name: "mail")
        let dupReq = try StudioRequest(
            text: "Tint Mail green and MAIL yellow",
            theme: .init(),
            locked: [],
            apps: [nil, firstMail, secondMail]
        )
        let dupUserRequestLine = try XCTUnwrap(
            dupReq.prompt.split(separator: "\n").first { $0.hasPrefix("User request: ") }
        )
        XCTAssertEqual(dupUserRequestLine, "User request: Tint slot-1 green and slot-1 yellow")
        XCTAssertFalse(dupUserRequestLine.contains("slot-2"))

        // Partial substring inside another word is NOT falsely replaced.
        let codeApp = AppRef(bundleID: "org.example.code", name: "Code")
        let boundaryReq = try StudioRequest(
            text: "Keep xcode and decode intact, tint Code orange",
            theme: .init(),
            locked: [],
            apps: [codeApp]
        )
        XCTAssertTrue(
            boundaryReq.prompt.contains("User request: Keep xcode and decode intact, tint slot-0 orange"),
            "Unexpected prompt: \(boundaryReq.prompt)"
        )
    }
}
