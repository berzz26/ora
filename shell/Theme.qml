pragma Singleton
import QtQuick

// Monochrome (Vercel-style) tokens — translated from the skill's `styles.css`
// dark palette. Grayscale only: the sole "accent" is `foreground`
// (near-white here). State is expressed with weight, borders, fill and
// opacity — never hue. Skill token name -> QML property below.
QtObject {
    // ── Surfaces ──
    readonly property color background: "#0a0a0a"      // --background (canvas)
    readonly property color card: "#101010"            // --card (surface)
    readonly property color popover: "#141414"         // --popover
    readonly property color muted: "#1a1a1a"           // --muted / --secondary
    readonly property color accentSurface: "#1f1f1f"   // --accent (hover fill)

    // ── Text / primary fill ──
    readonly property color foreground: "#fafafa"      // --foreground / --primary
    readonly property color primaryForeground: "#0a0a0a" // --primary-foreground

    // ── Borders / focus ──
    readonly property color border: "#262626"          // --border (1px separators)
    readonly property color input: "#2e2e2e"           // --input (control border)
    readonly property color ring: "#525252"            // --ring (focus-visible)

    // ── Selection (dark `--selection`: bg #404040, fg #fafafa) ──
    readonly property color selectionBackground: "#404040"
    readonly property color selectionForeground: "#fafafa"

    // ── Semantic text ramp (neutral scale only) ──
    readonly property color textSecondary: "#d4d4d4"   // neutral-300
    readonly property color textMuted: "#a3a3a3"       // --muted-foreground
    readonly property color textFaint: "#737373"       // neutral-500 (hints/meta)

    // ── Back-compat aliases (previous Theme names -> neutral tokens) ──
    readonly property color bgBase: card
    readonly property color bgSecondary: popover
    readonly property color bgElevated: accentSurface
    readonly property color textPrimary: foreground
    readonly property color borderStronger: ring

    // Type: Geist -> Inter -> system sans. QML takes one family; the
    // platform falls back when Inter is absent.
    readonly property string fontFamily: "Inter"
    readonly property string fontFallback: "Inter"
    readonly property string monoFontFamily: "DejaVu Sans Mono"
    readonly property int fontHuge: 28
    readonly property int fontTitle: 20
    readonly property int fontBody: 14
    readonly property int fontMeta: 12
    readonly property int fontMicro: 11
    readonly property int fontEyebrow: 10

    // Shape: controls rounded-md (6), cards rounded-xl (12), badges full pill.
    readonly property int radiusWindow: 12
    readonly property int radiusPanel: 12
    readonly property int radiusControl: 6
    readonly property int radiusBadge: 999
    readonly property int buttonSize: 32

    // Motion (skill: 150–350 ms, Vercel ease-out approximated by OutQuart).
    readonly property int motionFast: 150
    readonly property int motionNormal: 200
    readonly property int motionSlow: 220

    // Overlay sizing
    readonly property int pillWidth: 600
    readonly property int pillHeight: 64
    readonly property int pillHorizontalPadding: 20
    readonly property int responseMaxHeight: 340
    // PanelWindow is placed below the top layer surface on Omarchy. A small
    // offset keeps the card visually hugging the bar's centered pill.
    readonly property int topOffset: 12
    // Solid card surface (no glass): fully opaque by default.
    readonly property real backgroundOpacity: 1.0
}
