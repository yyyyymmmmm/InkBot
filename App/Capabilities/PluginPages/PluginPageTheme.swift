// [plugin-pages] The page plugin host's CSS variables from InkBot's own palette (light/dark, the skin, the Desktop Look),
// read for the page's trait collection. scripts/plugin-host/host.css maps the dashboard's tokens onto them.

import UIKit

enum PluginPageTheme {
    static func css(_ traits: UITraitCollection) -> String {
        func css(_ color: UIColor, alpha: CGFloat? = nil) -> String {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            let clamp = { (v: CGFloat) in Int((min(max(v, 0), 1) * 255).rounded()) }
            return "rgba(\(clamp(r)),\(clamp(g)),\(clamp(b)),\(String(format: "%.3f", alpha ?? a)))"
        }
        let dark = traits.userInterfaceStyle == .dark
        let desktop = Theme.isDesktop
        let radius: Int = desktop ? Int(InkBotShape.desktopRadius(.sheet).rounded()) : (DeviceWord.isMac ? Int(dp(12)) : 20)
        let vars: [(String, String)] = [
            ("--hq-scheme", dark ? "dark" : "light"),
            ("--hq-bg", css(InkBotPalette.groupedPage)),
            ("--hq-card", css(InkBotPalette.card)),
            ("--hq-label", css(InkBotPalette.label)),
            ("--hq-label2", css(InkBotPalette.label2)),
            ("--hq-label3", css(InkBotPalette.label3)),
            ("--hq-separator", css(InkBotPalette.separator)),
            ("--hq-tint", css(InkBotPalette.tint)),
            // [theme review M6] Words in the tint (a ghost or outlined button, a tag) read in its readable shade.
            ("--hq-tint-text", css(InkBotPalette.tintText)),
            ("--hq-on-tint", css(InkBotPalette.onTint)),
            ("--hq-fill", css(InkBotPalette.fill3)),
            ("--hq-segment", dark ? css(InkBotPalette.label, alpha: 0.18) : css(InkBotPalette.lifted)),   // the chosen tab; lifted is the card itself in dark
            ("--hq-red", css(InkBotPalette.red)),
            ("--hq-orange", css(InkBotPalette.orange)),
            ("--hq-green", css(ChatPalette.green)),
            // Floating chrome (a dialog, a toast) on glass: the card, see-through, with a thin edge (glass rule 5).
            ("--hq-glass", css(InkBotPalette.card, alpha: desktop ? 1 : 0.72)),
            ("--hq-glass-edge", dark ? "rgba(255,255,255,0.16)" : "rgba(0,0,0,0.08)"),
            ("--hq-radius", "\(radius)px"),
            ("--hq-card-border", desktop ? "1px solid \(css(InkBotPalette.stroke))" : "0 solid transparent"),
            ("--hq-page-pad", desktop || DeviceWord.isMac ? "\(dp(20))px" : "16px"),
            ("--hq-body-size", "\(Int(InkBotFont.scaled(15).rounded()))px"),
            // [mac] Mac polish #125: the iPad idiom drew the page at 77 %, so the host's 12 px tags and labels came out at 9 pt.
            // Its small sizes don't go under the app's own smallest there (`InkBotFont.macSmallest`, 10 pt on screen).
            ("--hq-text-min", DeviceWord.isMac ? "\(Int(InkBotFont.macSmallest))px" : "0px"),
        ]
        return ":root{" + vars.map { "\($0.0):\($0.1);" }.joined() + "color-scheme:\(dark ? "dark" : "light");}"
            + "*{scrollbar-width:none!important}::-webkit-scrollbar{display:none!important;width:0!important;height:0!important}"
    }
}
