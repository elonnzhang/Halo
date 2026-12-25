import XCTest
import CoreGraphics
@testable import HaloUI

final class GridChromeInsetTests: XCTestCase {
    private let pillCounts = [0, 1, 2, 5]
    private let menuBarInsets: [CGFloat] = [0, 24, 38]

    func testViewportTopSafeInsetMatrixForPillCountAndMenuBarInset() {
        for pillCount in pillCounts {
            let expectedBase: CGFloat = pillCount > 1 ? 86 : 52
            for menuBarInset in menuBarInsets {
                let inset = GridState.viewportTopSafeInset(
                    profilePillCount: pillCount,
                    menuBarInset: menuBarInset
                )
                XCTAssertEqual(
                    inset,
                    expectedBase + menuBarInset,
                    accuracy: 0.001,
                    "pillCount=\(pillCount) menuBarInset=\(menuBarInset)"
                )
            }
        }
    }

    func testViewportTopSafeInsetClampsNegativeMenuBarInsetToZero() {
        for pillCount in pillCounts {
            let expectedBase: CGFloat = pillCount > 1 ? 86 : 52
            XCTAssertEqual(
                GridState.viewportTopSafeInset(profilePillCount: pillCount, menuBarInset: -12),
                expectedBase,
                accuracy: 0.001,
                "pillCount=\(pillCount)"
            )
        }
    }

    func testCursorOffsetFromViewportCenterConsistentAcrossDisplaysAndChrome() {
        let frames = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 1920, y: -200, width: 2560, height: 1440),
        ]

        for frame in frames {
            for pillCount in pillCounts {
                for menuBarInset in menuBarInsets {
                    let topSafeInset = GridState.viewportTopSafeInset(
                        profilePillCount: pillCount,
                        menuBarInset: menuBarInset
                    )
                    let centerYDown = topSafeInset + (frame.height - topSafeInset) / 2
                    let centerMouse = CGPoint(x: frame.midX, y: frame.maxY - centerYDown)

                    let atCenter = GridState.cursorOffsetFromViewportCenter(
                        mouse: centerMouse,
                        panelFrame: frame,
                        topSafeInset: topSafeInset
                    )
                    XCTAssertEqual(atCenter.width, 0, accuracy: 0.001)
                    XCTAssertEqual(atCenter.height, 0, accuracy: 0.001)

                    // Cocoa screen coordinates are y-up; SwiftUI view offsets are y-down.
                    let shiftedMouse = CGPoint(x: centerMouse.x + 75, y: centerMouse.y + 45)
                    let shifted = GridState.cursorOffsetFromViewportCenter(
                        mouse: shiftedMouse,
                        panelFrame: frame,
                        topSafeInset: topSafeInset
                    )
                    XCTAssertEqual(shifted.width, 75, accuracy: 0.001)
                    XCTAssertEqual(shifted.height, -45, accuracy: 0.001)

                    let outsideMouse = CGPoint(x: frame.minX - 1, y: frame.midY)
                    XCTAssertEqual(
                        GridState.cursorOffsetFromViewportCenter(
                            mouse: outsideMouse,
                            panelFrame: frame,
                            topSafeInset: topSafeInset
                        ),
                        .zero
                    )
                }
            }
        }
    }

    @MainActor
    func testViewportTopSafeInsetAlignsZoomCenterWithLensHitTestCenter() {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let gridState = GridState()
        let lens = gridState.lens
        let ids = (0..<19).map { "com.example.app\($0)" }
        lens.sync(ids: ids, metrics: .scaled(1))

        for pillCount in pillCounts {
            for menuBarInset in menuBarInsets {
                let topSafeInset = GridState.viewportTopSafeInset(
                    profilePillCount: pillCount,
                    menuBarInset: menuBarInset
                )
                let centerYDown = topSafeInset + (frame.height - topSafeInset) / 2
                let viewCenter = CGPoint(x: frame.width / 2, y: centerYDown)
                let screenCenter = CGPoint(x: frame.minX + viewCenter.x, y: frame.maxY - viewCenter.y)

                let anchor = GridState.cursorOffsetFromViewportCenter(
                    mouse: screenCenter,
                    panelFrame: frame,
                    topSafeInset: topSafeInset
                )
                XCTAssertEqual(anchor.width, 0, accuracy: 0.001)
                XCTAssertEqual(anchor.height, 0, accuracy: 0.001)

                let hit = lens.hitTest(
                    viewPoint: viewCenter,
                    viewSize: frame.size,
                    topSafeInset: topSafeInset
                )
                XCTAssertEqual(
                    hit,
                    "com.example.app0",
                    "pillCount=\(pillCount) menuBarInset=\(menuBarInset)"
                )
            }
        }
    }
}
