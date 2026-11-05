import QtQuick
import "../"

Rectangle {
    id: root

    signal activated()

    property string symbol: ""
    property string tooltip: ""
    property bool enabled: true

    // Hover color transition
    property color hoverFill: mouseArea.containsMouse || mouseArea.pressed
        ? Theme.bgElevated
        : "transparent"

    implicitWidth: Math.max(Theme.buttonSize, label.implicitWidth + 18)
    implicitHeight: Theme.buttonSize
    radius: Theme.radiusControl

    color: hoverFill
    opacity: enabled ? 1.0 : 0.3

    Behavior on color { ColorAnimation { duration: 100 } }

    Text {
        anchors.centerIn: parent
        id: label
        text: root.symbol
        color: mouseArea.pressed ? Theme.textPrimary : Theme.textSecondary
        font.family: Theme.fontFamily
        font.pixelSize: root.symbol.length > 1 ? 12 : 14
        font.weight: root.symbol.length > 1 ? Font.Medium : Font.Normal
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
