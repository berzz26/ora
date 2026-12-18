import QtQuick
import "../"

// Ghost icon button (skill `variant="ghost"`, `icon-sm` = size-8):
// transparent at rest, muted/accent fill on hover, muted-foreground glyph
// that inverts to foreground when active. No border, no hue, subtle press.
Rectangle {
    id: root

    signal activated()

    property string symbol: ""
    property string tooltip: ""
    property bool enabled: true

    readonly property bool hovered: mouseArea.containsMouse
    readonly property bool pressed: mouseArea.pressed

    property color hoverFill: (hovered || pressed) ? Theme.accentSurface : "transparent"

    implicitWidth: Math.max(Theme.buttonSize, label.implicitWidth + 18)
    implicitHeight: Theme.buttonSize
    radius: Theme.radiusControl

    color: hoverFill
    opacity: enabled ? 1.0 : 0.35
    scale: pressed ? 0.985 : 1.0
    transformOrigin: Item.Center

    Behavior on color { ColorAnimation { duration: Theme.motionFast } }
    Behavior on scale { NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic } }

    Text {
        anchors.centerIn: parent
        id: label
        text: root.symbol
        color: (root.hovered || root.pressed) ? Theme.foreground : Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: root.symbol.length > 1 ? Theme.fontMeta : Theme.fontBody
        font.weight: root.symbol.length > 1 ? Font.Medium : Font.Normal
        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        enabled: root.enabled
        onClicked: root.activated()
    }
}
