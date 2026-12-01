// Generated from contracts/tokens/tokens.json by scripts/gen-tokens.mjs. Do not edit by hand.

/// One colour in both themes, as hex, with an opacity for each.
struct TokenColor: Hashable, Sendable {
    var dark: String
    var light: String
    var darkAlpha: Double = 1
    var lightAlpha: Double = 1
}

/// Syph's design tokens, shared with the Windows app.
enum Tokens {
    static let version = 1

    enum Color {
        static let bg = TokenColor(dark: "#0d0d0c", light: "#f8f7f3", darkAlpha: 1.00, lightAlpha: 1.00)
        static let surface = TokenColor(dark: "#151514", light: "#f0efea", darkAlpha: 1.00, lightAlpha: 1.00)
        static let surface2 = TokenColor(dark: "#1c1c1b", light: "#e8e7e1", darkAlpha: 1.00, lightAlpha: 1.00)
        static let surface3 = TokenColor(dark: "#262624", light: "#dedcd5", darkAlpha: 1.00, lightAlpha: 1.00)
        static let border = TokenColor(dark: "#2a2a28", light: "#e0ded7", darkAlpha: 1.00, lightAlpha: 1.00)
        static let text = TokenColor(dark: "#ecebe6", light: "#191917", darkAlpha: 1.00, lightAlpha: 1.00)
        static let muted = TokenColor(dark: "#98978f", light: "#6b6a63", darkAlpha: 1.00, lightAlpha: 1.00)
        static let faint = TokenColor(dark: "#5c5b56", light: "#a3a198", darkAlpha: 1.00, lightAlpha: 1.00)
        static let accent = TokenColor(dark: "#a9b8cc", light: "#3f5573", darkAlpha: 1.00, lightAlpha: 1.00)
        static let accentInk = TokenColor(dark: "#0d0d0c", light: "#ffffff", darkAlpha: 1.00, lightAlpha: 1.00)
        static let primary = TokenColor(dark: "#ecebe6", light: "#191917", darkAlpha: 1.00, lightAlpha: 1.00)
        static let primaryInk = TokenColor(dark: "#0d0d0c", light: "#f8f7f3", darkAlpha: 1.00, lightAlpha: 1.00)
        static let ok = TokenColor(dark: "#8fb59a", light: "#3e7a51", darkAlpha: 1.00, lightAlpha: 1.00)
        static let warn = TokenColor(dark: "#d3b673", light: "#93701f", darkAlpha: 1.00, lightAlpha: 1.00)
        static let err = TokenColor(dark: "#d68a7f", light: "#a64b3f", darkAlpha: 1.00, lightAlpha: 1.00)
        static let addBg = TokenColor(dark: "#8fb59a", light: "#3e7a51", darkAlpha: 0.10, lightAlpha: 0.09)
        static let delBg = TokenColor(dark: "#d68a7f", light: "#a64b3f", darkAlpha: 0.10, lightAlpha: 0.09)
    }

    /// Higher-contrast text colours the iPhone uses for small print.
    enum Phone {
        static let muted = TokenColor(dark: "#98978f", light: "#5e5d57", darkAlpha: 1.00, lightAlpha: 1.00)
        static let faint = TokenColor(dark: "#84837c", light: "#706f68", darkAlpha: 1.00, lightAlpha: 1.00)
    }

    static let radius: Double = 14
    static let sidebarWidth: Double = 268
    static let titlebarHeight: Double = 40
    static let textSize: Double = 14
    static let codeSize: Double = 12.5

    enum Font {
        static let sans = "Geist-Regular"
        static let sansFamily = "Geist"
        static let serif = "InstrumentSerif-Regular"
        static let mono = "GeistMono-Regular"
        static let monoFamily = "Geist Mono"
    }
}
