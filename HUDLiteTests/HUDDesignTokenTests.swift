import XCTest
import SwiftUI
import UIKit
@testable import HUDLite

/// Design tokens: text contrast (WCAG 4.5:1).
///
/// `mint` (#C96F4A) is 3.59:1 with white and 3.47:1 on panel, so it is
/// graphics-only now. Text uses `mintText`, text-bearing fills use
/// `mintFill` (both #A1593B light / #E08A68 dark); `muted` light is
/// #6F6960. These tests pin the computed ratios, so a future token
/// change that drops below 4.5:1 fails here instead of shipping.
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

    /// Every text/background pair must clear 4.5:1 in both modes.
    private func assertTextContrast(_ fg: Color, _ bg: Color,
                                    file: StaticString = #filePath, line: UInt = #line) {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let value = ratio(fg, bg, style)
            XCTAssertGreaterThanOrEqual(value, 4.5,
                "contrast \(String(format: "%.2f", value)):1 below 4.5:1 in \(style == .light ? "light" : "dark") mode",
                file: file, line: line)
        }
    }

    func testWhiteOnMintFill() {
        // User bubbles, primary buttons, send buttons: white on fill.
        assertTextContrast(ExpeditionStyle.onMint, ExpeditionStyle.mintFill)
    }

    func testMintTextOnSurfaces() {
        assertTextContrast(ExpeditionStyle.mintText, ExpeditionStyle.panel)
        assertTextContrast(ExpeditionStyle.mintText, ExpeditionStyle.background)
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
