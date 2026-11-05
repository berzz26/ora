pragma Singleton
import QtQuick

QtObject {
    // Base colors
    readonly property color bgBase: "#17181D"
    readonly property color bgSecondary: "#202127"
    readonly property color bgElevated: "#292A32"

    // Text
    readonly property color textPrimary: "#F4F3F8"
    readonly property color textSecondary: "#A2A1AD"
    readonly property color textMuted: "#747480"

    // Accents
    readonly property color accent: "#B7A0FF"
    readonly property color accentSecondary: "#86B9FF"
    readonly property color danger: "#FF8CA8"

    // Border / shadow
    readonly property color border: Qt.rgba(1, 1, 1, 0.09)
    readonly property color borderStronger: Qt.rgba(1, 1, 1, 0.15)

    // Type
    readonly property string fontFamily: "Inter"
    readonly property string fontFallback: "Noto Sans"
    readonly property string monoFontFamily: "DejaVu Sans Mono"
    readonly property int fontHuge: 32
    readonly property int fontTitle: 22
    readonly property int fontBody: 16
    readonly property int fontMeta: 13
    readonly property int fontMicro: 11

    // Shape
    readonly property int radiusWindow: 22
    readonly property int radiusPanel: 16
    readonly property int radiusControl: 10
    readonly property int buttonSize: 34

    // Overlay sizing
    readonly property int pillWidth: 600
    readonly property int pillHeight: 64
    readonly property int pillHorizontalPadding: 20
    readonly property int responseMaxHeight: 340
    // PanelWindow is placed below the top layer surface on Omarchy. A small
    // offset keeps the card visually hugging the bar's centered pill.
    readonly property int topOffset: 12
    readonly property real backgroundOpacity: 0.94
}
