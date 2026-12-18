import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "components"

Item {
    id: root

    // ── Public API ──
    property string text: ""
    property string question: ""
    property bool hasError: false
    property bool isStreaming: false
    property string headerLabel: hasError ? "ORA" : "QUICK EXPLANATION"
    property string footerLabel: "Gemini Flash-Lite"

    signal copyRequested()
    signal retryRequested()
    signal followUp()

    // ── Sizing: grow with content, cap at max, scroll inside ──
    readonly property int contentMinHeight: 44
    readonly property bool scrollable: answerView.contentHeight > answerView.height + 2

    implicitHeight: cardColumn.implicitHeight

    opacity: visible ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.InCubic } }

    onTextChanged: {
        if (!root.isStreaming) answerView.contentY = 0;
        else if (root.scrollable) answerView.contentY = answerView.contentHeight;
    }

    // ───────────────────────── markdown-lite ─────────────────────────
    function escHtml(s) {
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    function inlineMd(s) {
        s = s.replace(/`([^`\n]+)`/g, function (m, c) {
            // Inline code: mono + full-strength foreground, never a hue.
            return '<font face="' + Theme.monoFontFamily + '" color="' + Theme.foreground + '">' + c + "</font>";
        });
        s = s.replace(/\*\*([^*\n]+)\*\*/g, "<b>$1</b>");
        s = s.replace(/\*([^*\n]+)\*/g, "<i>$1</i>");
        return s;
    }

    function mdToHtml(md) {
        var out = "";
        var inList = false;
        var paras = md.split(/\n{2,}/);
        for (var p = 0; p < paras.length; p++) {
            var para = paras[p];
            if (!para.trim()) continue;
            var isBullets = true;
            var lines = para.split("\n");
            for (var l = 0; l < lines.length; l++) {
                if (!/^[-*]\s+/.test(lines[l].trim())) { isBullets = false; break; }
            }
            if (isBullets) {
                if (!inList) { out += "<ul>"; inList = true; }
                for (var b = 0; b < lines.length; b++) {
                    out += "<li>" + inlineMd(lines[b].trim().replace(/^[-*]\s+/, "")) + "</li>";
                }
                continue;
            }
            if (inList) { out += "</ul>"; inList = false; }
            out += para.split("\n").map(inlineMd).join("<br>");
            if (p < paras.length - 1) out += "<br>";
        }
        if (inList) out += "</ul>";
        return out;
    }

    ColumnLayout {
        id: cardColumn

        // Keep the panel's implicit height measurable by the outer card.
        // Anchoring the bottom here creates a circular implicit-height
        // calculation and can clip the footer.
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 10

        // ── Header row: glyph + eyebrow label (+ solid error badge) ──
        // Eyebrow: 10px uppercase, wide tracking, muted. Errors are conveyed
        // with an inverted solid badge, never a colored icon (skill rule).
        Row {
            id: headerRow
            Layout.topMargin: 3
            spacing: 7

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\u2726"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMicro
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.headerLabel
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontEyebrow
                font.weight: Font.DemiBold
                font.letterSpacing: 1.4
            }

            // Solid badge: primary fill (foreground), label does the talking.
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.hasError
                width: errorBadgeLabel.implicitWidth + 14
                height: 18
                radius: Theme.radiusBadge
                color: Theme.foreground

                Text {
                    id: errorBadgeLabel
                    anchors.centerIn: parent
                    text: "Error"
                    color: Theme.primaryForeground
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMicro
                    font.weight: Font.Medium
                }
            }
        }

        // ── Question echo ──
        Item {
            id: questionText
            visible: root.question !== ""
            Layout.fillWidth: true
            Layout.preferredHeight: 34

            // Inset panel: muted fill + single border, small radius.
            Rectangle {
                anchors.fill: parent
                radius: Theme.radiusControl
                color: Theme.muted
                border.color: Theme.border
                border.width: 1
            }

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: root.question
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: 13
                elide: Text.ElideRight
                wrapMode: Text.NoWrap
                textFormat: Text.PlainText
            }
        }

        // ── Answer area ──
        Flickable {
            id: answerView

            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(
                root.contentMinHeight,
                Math.min(answerText.implicitHeight, Theme.responseMaxHeight)
            )
            Layout.minimumHeight: root.hasError ? 44 : root.contentMinHeight
            Layout.maximumHeight: Theme.responseMaxHeight
            contentWidth: width
            contentHeight: answerText.implicitHeight
            clip: true
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds
            // Once a drag starts selecting text, stop flicking so a long
            // vertical selection isn't stolen by the scroll gesture.
            interactive: root.scrollable && answerText.selectedText === ""
            maximumFlickVelocity: 900

            ScrollBar.vertical: ScrollBar {
                policy: root.scrollable ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                contentItem: Rectangle {
                    implicitWidth: 3
                    radius: 1.5
                    color: Theme.ring
                }
            }

            Text {
                id: answerText
                width: answerView.width
                height: implicitHeight
                text: {
                    if (root.hasError) {
                        var msg = root.text || "Something went wrong.";
                        return msg;
                    }
                    var t = root.text;
                    if (root.isStreaming && t.length > 0)
                        t += " <font color='" + Theme.foreground + "'>▍</font>";
                    return t.length > 0 ? root.mdToHtml(t) : "";
                }
                textFormat: root.hasError ? Text.PlainText : Text.RichText
                color: root.hasError ? Theme.textSecondary : Theme.foreground
                wrapMode: Text.Wrap
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                lineHeight: 1.52
                // Drag to select (double-click selects a word too). Gray
                // selection, matching the input field. The selection is
                // auto-copied to the clipboard once the drag settles.
                selectByMouse: true
                persistentSelection: true
                selectionColor: Theme.selectionBackground
                selectedTextColor: Theme.selectionForeground
                onLinkActivated: function (link) {
                    Quickshell.execDetached(["xdg-open", link]);
                }
            }

            // Debounced auto-copy: fires 400ms after the selection stops
            // changing (i.e. the drag settled), so partial drags don't
            // clobber the clipboard mid-gesture. Plain Text exposes no
            // selection-changed signal in this Qt version, so a light
            // poll watches `selectedText` instead.
            Timer {
                id: copyTimer
                interval: 400
                repeat: false
                onTriggered: {
                    if (answerText.selectedText.trim() !== "")
                        Quickshell.execDetached(["wl-copy", "--", answerText.selectedText]);
                }
            }

            Timer {
                id: selectionPoll
                interval: 150
                repeat: true
                running: root.visible
                property string lastSelection: ""
                onTriggered: {
                    var s = answerText.selectedText || "";
                    if (s !== lastSelection) {
                        lastSelection = s;
                        if (s !== "") copyTimer.restart();
                        else copyTimer.stop();
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.border
        }

        // ── Footer row: model label + actions ──
        RowLayout {
            id: footerRow
            Layout.fillWidth: true
            Layout.bottomMargin: 1
            spacing: 8

            Text {
                text: root.footerLabel
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMeta
            }

            Item { Layout.fillWidth: true }

            Text {
                // Follow-up hint while / after reading
                visible: !root.hasError && !root.isStreaming
                text: "Ctrl+Enter follow-up · Esc"
                color: Theme.textFaint
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMicro
            }

            IconButton {
                symbol: "Copy"
                tooltip: "Copy answer"
                enabled: root.text.length > 0
                onActivated: root.copyRequested()
            }

            IconButton {
                symbol: "\u21BB"
                tooltip: "Retry"
                onActivated: root.retryRequested()
            }
        }
    }
}
