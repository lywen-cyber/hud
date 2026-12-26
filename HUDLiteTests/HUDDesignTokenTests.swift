import XCTest
import SwiftUI
import UIKit
@testable import HUDLite

/// Design tokens: text contrast.
///
/// `mint` / `mintFill` are the logo Blob terracotta #D85E2C (light)
/// / #E08A68 (dark). Small terracotta text uses `mintText`, the
/// darkened warm #A1593B (5.11:1 on panel, 4.94:1 on background in
/// light mode — the full 4.5:1 bar). The logo #D85E2C survives only
/// as `mintTextBright` for large text (≥14pt bold / ≥18pt), icons
/// and strokes, pinned at the 3:1 large-text bar (3.56-3.69:1 in
/// light mode; dark mode is 6.43-7.04:1). White on #D85E2C is 3.78:1
/// (user bubbles / primary buttons, pinned at 3:1). Every other pair
/// stays at 4.5:1; a future token change that drops below its bar
/// fails here instead of shipping.
final class HUDDesignTokenTests: XCTestCase {

    private func rgb(_ color: Color, _ style: UIUserInterfaceStyle) -> (Double, Double, Double) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: &a), "token did not resolve to RGB")
        return (Double(r), Double(g), Double(b))
    }

    private func luminance(_ rgb: (Double, Double, Double)) -> Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(rgb.0) + 0.7152 * lin(rgb.1) + 0.0722 * lin(rgb.2)
    }

    private func ratio(_ fg: Color, _ bg: Color, _ style: UIUserInterfaceStyle) -> Double {
        let l1 = luminance(rgb(fg, style)), l2 = luminance(rgb(bg, style))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// A text/background pair must clear `minimum` in both modes.
    /// Default is the 4.5:1 WCAG AA bar; `mintTextBright` pairs pass
    /// 3.0 (the large-text bar) — logo color, large text only.
    private func assertTextContrast(_ fg: Color, _ bg: Color, minimum: Double = 4.5,
                                    file: StaticString = #filePath, line: UInt = #line) {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let value = ratio(fg, bg, style)
            XCTAssertGreaterThanOrEqual(value, minimum,
                "contrast \(String(format: "%.2f", value)):1 below \(minimum):1 in \(style == .light ? "light" : "dark") mode",
                file: file, line: line)
        }
    }

    func testWhiteOnMintFill() {
        // User bubbles, primary buttons, send buttons: white on fill.
        // Logo color priority (user, 2026-12-25): #D85E2C is 3.78:1
        // with white in light mode, so this pair is pinned at 3:1.
        assertTextContrast(ExpeditionStyle.onMint, ExpeditionStyle.mintFill, minimum: 3.0)
    }

    func testMintTextOnSurfaces() {
        // Small-text token: darkened warm terracotta #A1593B, 5.11:1
        // on panel and 4.94:1 on background in light mode — the full
        // 4.5:1 bar (2026-12-26: the logo #D85E2C at 3.56-3.69:1
        // moved to mintTextBright for large text only).
        assertTextContrast(ExpeditionStyle.mintText, ExpeditionStyle.panel)
        assertTextContrast(ExpeditionStyle.mintText, ExpeditionStyle.background)
    }

    func testMintTextBrightOnSurfaces() {
        // Logo #D85E2C for large text (≥14pt bold / ≥18pt), icons and
        // strokes only: 3.56-3.69:1 in light mode, pinned at the 3:1
        // large-text bar — never for small text.
        assertTextContrast(ExpeditionStyle.mintTextBright, ExpeditionStyle.panel, minimum: 3.0)
        assertTextContrast(ExpeditionStyle.mintTextBright, ExpeditionStyle.background, minimum: 3.0)
    }

    func testMutedOnSurfaces() {
        assertTextContrast(ExpeditionStyle.muted, ExpeditionStyle.panel)
        assertTextContrast(ExpeditionStyle.muted, ExpeditionStyle.background)
    }

    func testSkyOnBackground() {
        // Diamond count is footnote text on the page background.
        assertTextContrast(ExpeditionStyle.sky, ExpeditionStyle.background)
    }

    func testSceneMutedOnSceneTop() {
        // "下一步行动" card detail on the scene header background.
        assertTextContrast(ExpeditionStyle.sceneMuted, ExpeditionStyle.sceneTop)
    }
}
