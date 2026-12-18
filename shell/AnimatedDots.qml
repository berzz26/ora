import QtQuick
import "."

Row {
    id: root

    property bool running: visible

    spacing: 4

    Repeater {
        model: 3

        delegate: Rectangle {
            id: dot

            required property int index

            width: 5
            height: 5
            radius: 2.5
            color: Theme.foreground
            opacity: 0.35

            SequentialAnimation on opacity {
                running: root.running
                loops: Animation.Infinite

                PauseAnimation { duration: dot.index * 160 }
                NumberAnimation {
                    to: 0.9
                    duration: 260
                    easing.type: Easing.OutQuad
                }
                NumberAnimation {
                    to: 0.35
                    duration: 260
                    easing.type: Easing.InQuad
                }
                PauseAnimation { duration: 620 - dot.index * 160 }
            }
        }
    }
}
