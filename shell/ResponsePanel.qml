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
        s = escHtml(s);
        s = s.replace(/`([^`\n]+)`/g, function (m, c) {
            // Inline code: mono + full-strength foreground, never a hue.
            return '<font face="' + Theme.monoFontFamily + '" color="' + Theme.foreground + '">' + c + "</font>";
        });
        s = s.replace(/\*\*([^*\n]+)\*\*/g, "<b>$1</b>");
        s = s.replace(/\*([^*\n]+)\*/g, "<i>$1</i>");
        s = s.replace(/_([^_\n]+)_/g, "<i>$1</i>");
        s = s.replace(/\[([^\]]+)\]\((https?:[^)\s]+)\)/g, '<a href="$2">$1</a>');
        return s;
    }

    // Fenced code block: mono lines on a muted block fill. Leading spaces
    // become &nbsp; so indentation survives rich-text whitespace collapsing.
    function codeBlockHtml(codeLines) {
        var body = codeLines.map(function (l) {
            var esc = escHtml(l).replace(/\t/g, "&nbsp;&nbsp;&nbsp;&nbsp;");
            return esc.replace(/^ +/, function (m) {
                var pad = "";
                for (var i = 0; i < m.length; i++) pad += "&nbsp;";
                return pad;
            });
        }).join("<br>");
        if (body === "") body = " ";
        return '<p style="background-color:' + Theme.muted + '"><font face="' + Theme.monoFontFamily + '">' + body + "</font></p>";
    }

    function mdToHtml(md) {
        var out = "";
        var inUl = false;
        var inOl = false;
        var inCode = false;
        var codeLines = [];

        function closeLists() {
            if (inUl) { out += "</ul>"; inUl = false; }
            if (inOl) { out += "</ol>"; inOl = false; }
        }
        function flushCode() {
            out += codeBlockHtml(codeLines);
            codeLines = [];
        }

        var lines = md.split("\n");
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i];
            var t = line.trim();
            var m;

            // Fenced code block delimiters ``` / ```lang
            if (/^```/.test(t)) {
                if (!inCode) { closeLists(); inCode = true; codeLines = []; }
                else { flushCode(); inCode = false; out += "<br>"; }
                continue;
            }
            if (inCode) { codeLines.push(line); continue; }

            if (t === "") { closeLists(); out += "<br>"; continue; }

            // Heading (# .. ######)
            m = t.match(/^(#{1,6})\s+(.*)$/);
            if (m) {
                closeLists();
                var size = m[1].length === 1 ? 5 : (m[1].length === 2 ? 4 : 3);
                out += '<p><b><font size="' + size + '">' + inlineMd(m[2]) + "</font></b></p>";
                continue;
            }

            // Horizontal rule
            if (/^([-*_])(\s*\1){2,}$/.test(t)) {
                closeLists();
                out += "<p>" + inlineMd("─ ─ ─ ─ ─ ─ ─ ─ ─") + "</p>";
                continue;
            }

            // Bullet list
            m = t.match(/^[-*+]\s+(.*)$/);
            if (m) {
                if (inOl) { out += "</ol>"; inOl = false; }
                if (!inUl) { out += "<ul>"; inUl = true; }
                out += "<li>" + inlineMd(m[1]) + "</li>";
                continue;
            }

            // Numbered list
            m = t.match(/^\d+[.)]\s+(.*)$/);
            if (m) {
                if (inUl) { out += "</ul>"; inUl = false; }
                if (!inOl) { out += "<ol>"; inOl = true; }
                out += "<li>" + inlineMd(m[1]) + "</li>";
                continue;
            }

            // Blockquote
            m = t.match(/^>\s?(.*)$/);
            if (m) {
                closeLists();
                out += "<blockquote>" + inlineMd(m[1]) + "</blockquote>";
                continue;
            }

            closeLists();
            // TextEdit has no lineHeight property (unlike Text), so use
            // proportional CSS line-height on the paragraph block.
            out += '<p style="line-height:140%">' + inlineMd(line) + "</p>";
        }
        if (inCode) flushCode();
        closeLists();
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
                Math.min(answerText.contentHeight, Theme.responseMaxHeight)
            )
            Layout.minimumHeight: root.hasError ? 44 : root.contentMinHeight
            Layout.maximumHeight: Theme.responseMaxHeight
            contentWidth: width
            contentHeight: answerText.contentHeight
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

            // Read-only TextEdit (plain Text has no selection support in
            // Qt6): drag to select, double-click selects a word. Gray
            // selection matching the input field; the selection is
            // auto-copied once the drag settles (see copyTimer below).
            TextEdit {
                id: answerText
                width: answerView.width
                height: contentHeight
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
                textFormat: root.hasError ? TextEdit.PlainText : TextEdit.RichText
                color: root.hasError ? Theme.textSecondary : Theme.foreground
                wrapMode: TextEdit.WordWrap
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                readOnly: true
                selectByMouse: true
                persistentSelection: true
                activeFocusOnPress: false
                cursorVisible: false
                selectionColor: Theme.selectionBackground
                selectedTextColor: Theme.selectionForeground
                onSelectedTextChanged: {
                    if (selectedText !== "") copyTimer.restart();
                    else copyTimer.stop();
                }
                onLinkActivated: function (link) {
                    Quickshell.execDetached(["xdg-open", link]);
                }
            }

            // Debounced auto-copy: fires 400ms after the selection stops
            // changing (i.e. the drag settled), so partial drags don't
            // clobber the clipboard mid-gesture.
            Timer {
                id: copyTimer
                interval: 400
                repeat: false
                onTriggered: {
                    if (answerText.selectedText.trim() !== "")
                        Quickshell.execDetached(["wl-copy", "--", answerText.selectedText]);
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
