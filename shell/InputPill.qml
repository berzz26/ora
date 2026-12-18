import QtQuick
import QtQuick.Layouts
import "../"

Rectangle {
    id: root

    signal submit(string question)
    // Ctrl+V pressed: shell tries to attach a clipboard image first and
    // falls back to a text paste (see `pasteText`) when there is none.
    signal pasteImageRequested()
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

    // Text fallback for Ctrl+V when the clipboard holds no image.
    function pasteText() {
        field.forceActiveFocus();
        field.paste();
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

        // Brand glyph — neutral foreground, muted when idle (no accent hue)
        Text {
            Layout.leftMargin: 6
            text: "\u2726"
            color: field.activeFocus ? Theme.foreground : Theme.textMuted
            font.family: Theme.fontFallback
            font.pixelSize: 16
            Layout.alignment: Qt.AlignVCenter
            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        }

        // Input area (fills the pill)
        TextInput {
            id: field

            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter

            color: Theme.foreground
            font.family: Theme.fontFallback
            font.pixelSize: Theme.fontBody
            cursorVisible: activeFocus
            cursorDelegate: Rectangle {
                implicitWidth: 2
                radius: 1
                color: Theme.foreground
                visible: parent.activeFocus
            }
            selectByMouse: true
            // Gray selection (skill dark --selection), never a hue.
            selectionColor: Theme.selectionBackground
            selectedTextColor: Theme.selectionForeground
            clip: true
            verticalAlignment: TextInput.AlignVCenter
            persistentSelection: false
            activeFocusOnTab: true

            onAccepted: {
                if (!root.visible)
                    return;
                if (text.trim() !== "")
                    root.submit(text);
                else
                    root.submit("");
            }

            // Intercept Ctrl+V before the built-in text paste so an
            // image on the clipboard can be attached instead. The shell
            // calls pasteText() back if there is no image.
            Keys.onPressed: function (event) {
                if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_V) {
                    event.accepted = true;
                    root.pasteImageRequested();
                }
            }

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.placeholderText
                color: Theme.textMuted
                font.family: Theme.fontFallback
                font.pixelSize: Theme.fontBody
                visible: field.text === ""
            }
        }

        // Keyboard hint chip — muted fill + 1px border, small radius (badge)
        Rectangle {
            Layout.rightMargin: 2
            Layout.alignment: Qt.AlignVCenter
            width: hintRow.width + 16
            height: 22
            radius: Theme.radiusControl
            color: Theme.muted
            border.color: Theme.border
            border.width: 1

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
