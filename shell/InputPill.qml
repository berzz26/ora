import QtQuick
import QtQuick.Layouts
import "../"

Rectangle {
    id: root

    signal submit(string question)
    property string placeholderText: "What would you like explained?"

    implicitHeight: 34
    color: "transparent"

    function clear() {
        field.clear();
    }

    function takeFocus() {
        field.forceActiveFocus();
        field.cursorPosition = field.text.length;
    }

    onVisibleChanged: {
        if (visible) {
            takeFocus();
        } else {
            // A hidden TextInput keeps activeFocus and stale text; without
            // this, Ctrl+Enter in the response view is delivered to the
            // invisible field and resubmits the previous question.
            field.text = "";
            field.focus = false;
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 14

        // Accent glyph
        Text {
            Layout.leftMargin: 6
            text: "\u2726"
            color: Theme.accent
            font.family: Theme.fontFallback
            font.pixelSize: 16
            Layout.alignment: Qt.AlignVCenter
        }

        // Input area (fills the pill)
        TextInput {
            id: field

            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter

            color: Theme.textPrimary
            font.family: Theme.fontFallback
            font.pixelSize: 15
            cursorVisible: activeFocus
            cursorDelegate: Rectangle {
                implicitWidth: 2
                radius: 1
                color: Theme.accent
                visible: parent.activeFocus
            }
            selectByMouse: true
            selectionColor: Theme.accentSecondary
            selectedTextColor: Theme.bgBase
            clip: true
            verticalAlignment: TextInput.AlignVCenter
            persistentSelection: false
            activeFocusOnTab: true

            onAccepted: {
                if (!root.visible)
                    return;
                if (text.trim() !== "")
                    root.submit(text);
            }

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.placeholderText
                color: Theme.textMuted
                font.family: Theme.fontFallback
                font.pixelSize: 15
                visible: field.text === ""
            }
        }

        // Keyboard hint chip
        Rectangle {
            Layout.rightMargin: 2
            Layout.alignment: Qt.AlignVCenter
            width: hintRow.width + 16
            height: 22
            radius: 11
            color: Qt.rgba(1, 1, 1, 0.04)
            border.color: Qt.rgba(1, 1, 1, 0.07)

            RowLayout {
                id: hintRow
                anchors.centerIn: parent
                spacing: 4

                Text {
                    text: "\u21B5"
                    color: Theme.textMuted
                    font.family: Theme.fontFallback
                    font.pixelSize: Theme.fontMicro
                    Layout.alignment: Qt.AlignVCenter
                }
                Text {
                    text: "Enter"
                    color: Theme.textMuted
                    font.family: Theme.fontFallback
                    font.pixelSize: Theme.fontMicro
                    Layout.alignment: Qt.AlignVCenter
                }
            }
        }
    }
}
