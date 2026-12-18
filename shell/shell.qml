//@ pragma UseQApplication
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import "."

ShellRoot {
    id: root

    // ── UI state ──
    property bool shown: false
    // "input" | "loading" | "response" | "error"
    property string uiState: "input"
    property string streamedText: ""
    property string lastQuestion: ""
    // Follow-up context exists only for the current visible interaction.
    property bool followUpMode: false
    property string contextQuestion: ""
    property string contextAnswer: ""
    property int overlayWidth: Theme.pillWidth
    property int topOffset: Theme.topOffset
    property real backgroundOpacity: Theme.backgroundOpacity
    property string modelLabel: "Gemini Flash-Lite"
    // Clipboard image attachment (Ctrl+V). Retained across asks/follow-ups
    // until detached, replaced, or a fresh summon (`showOverlay`).
    property bool imageAttached: false
    property string imageLabel: ""
    property bool imageAttaching: false
    property string attachError: ""
    // True between Ctrl+V and the backend's reply: if the clipboard has no
    // image, the pending Ctrl+V falls back to a plain text paste.
    property bool pendingTextPaste: false

    readonly property bool expanded: uiState === "loading" || uiState === "response" || uiState === "error"
    readonly property bool busy: backend.pendingId !== ""

    // The response panel is not focusable, so key handling must fall back to
    // keyCatcher; a hidden TextInput can otherwise strand active focus.
    onUiStateChanged: {
        if (uiState === "response" || uiState === "error")
            keyCatcher.forceActiveFocus();
    }

    // ────────────────────────── helpers ──────────────────────────
    function showOverlay() {
        if (shown) return;
        // Fresh interaction every summon: clear any previous Q&A
        streamedText = "";
        lastQuestion = "";
        followUpMode = false;
        contextQuestion = "";
        contextAnswer = "";
        backend.detachImage();
        uiState = "input";
        shown = true;
        Qt.callLater(inputPill.takeFocus);
    }

    function dismiss() {
        if (!shown) return;
        if (busy) backend.cancel();
        backend.detachImage();
        shown = false;
        uiState = "input";
        streamedText = "";
        lastQuestion = "";
        followUpMode = false;
        contextQuestion = "";
        contextAnswer = "";
        inputPill.clear();
    }

    function resetToInput() {
        if (busy) backend.cancel();
        backend.detachImage();
        uiState = "input";
        streamedText = "";
        lastQuestion = "";
        followUpMode = false;
        contextQuestion = "";
        contextAnswer = "";
        inputPill.clear();
        Qt.callLater(inputPill.takeFocus);
    }

    function enableFollowUp() {
        if (busy || streamedText.trim() === "" || lastQuestion.trim() === "") return;
        contextQuestion = lastQuestion;
        contextAnswer = streamedText;
        followUpMode = true;
        streamedText = "";
        uiState = "input";
        inputPill.clear();
        Qt.callLater(inputPill.takeFocus);
    }

    function submit(question) {
        var q = question.trim();
        if (busy) return;
        if (q === "" && !imageAttached) return;
        if (q === "") q = "Describe this image.";
        attachError = "";
        lastQuestion = q;
        streamedText = "";
        Qt.inputMethod.hide();
        uiState = "loading";
        var request = q;
        if (followUpMode) {
            request = "Original question: " + contextQuestion
                + "\nOriginal explanation: " + contextAnswer
                + "\n\nFollow-up question: " + q;
        }
        followUpMode = false;
        backend.ask(request);
    }

    function resubmit() {
        submit(lastQuestion);
    }

    function copyAnswer() {
        if (streamedText.length > 0)
            backend.copyToClipboard(streamedText);
    }

    function focusedScreen() {
        var monitor = Hyprland.focusedMonitor;
        if (monitor && monitor.name) {
            for (var i = 0; i < Quickshell.screens.length; i++) {
                if (String(Quickshell.screens[i].name) === String(monitor.name))
                    return Quickshell.screens[i];
            }
        }
        return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null;
    }

    PanelWindow {
        id: overlay

        // Invisible when hidden, zero resource footprint beyond the surface
        visible: root.shown
        exclusionMode: ExclusionMode.Ignore
        focusable: root.shown
        color: "transparent"
        screen: root.focusedScreen()

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickask-overlay"
        WlrLayershell.keyboardFocus: root.shown
            ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        // Do not reserve layout space. The pill floats below the bar.
        WlrLayershell.exclusiveZone: 0

        anchors.top: true
        anchors.left: true
        anchors.right: true
        anchors.bottom: true

        implicitWidth: screen ? screen.width : 1920
        implicitHeight: screen ? screen.height : 1080

        onVisibleChanged: {
            if (visible) Qt.callLater(inputPill.takeFocus);
            else if (root.busy) root.dismiss();
        }

        // Full-screen focus scrim: the answer card remains the only bright,
        // interactive element while the rest of the desktop recedes.
        Rectangle {
            id: scrim
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.28)
            opacity: root.shown ? 1 : 0
            Behavior on opacity {
                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                onClicked: root.dismiss()
            }
        }

        // ── Global keyboard handling for non-input states ──
        // Keys can't attach to the panel window itself (not an Item),
        // so use a FocusScope as the default event receiver.
        FocusScope {
            id: keyCatcher

            focus: true
            anchors.fill: parent

            Keys.onEscapePressed: root.dismiss()
            Keys.onReturnPressed: function (event) {
                event.accepted = true;
                if (event.modifiers & Qt.ControlModifier) {
                    if (root.expanded && !root.busy) root.enableFollowUp();
                } else if (root.expanded && !root.busy) {
                    root.resetToInput();
                }
            }
            Keys.onEnterPressed: function (event) {
                event.accepted = true;
                if (event.modifiers & Qt.ControlModifier) {
                    if (root.expanded && !root.busy) root.enableFollowUp();
                } else if (root.expanded && !root.busy) {
                    root.resetToInput();
                }
            }
            Keys.onPressed: function (event) {
                if (!(event.modifiers & Qt.ControlModifier)) return;
                if (event.key === Qt.Key_C && root.expanded) {
                    event.accepted = true;
                    root.copyAnswer();
                } else if (event.key === Qt.Key_V && root.uiState === "response" && !root.busy) {
                    // Paste an image to ask about it in a follow-up.
                    event.accepted = true;
                    root.enableFollowUp();
                    backend.attachImage();
                }
            }
        }

        // ── The card ──
        Rectangle {
            id: card

            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: root.topOffset

            width: Math.min(root.overlayWidth, Math.max(320, parent.width - 32))
            // cardContent does not include the outer 14px/16px card padding.
            // Add it explicitly so the footer never lands under the rounded
            // bottom edge. Keep the expanded surface inside the monitor.
            height: root.expanded
                ? Math.min(
                    cardContent.implicitHeight + 30,
                    Math.max(Theme.pillHeight, parent.height - root.topOffset - 16)
                  )
                : Theme.pillHeight + ((root.imageAttached || root.imageAttaching || root.attachError !== "") ? 36 : 0)

            visible: opacity > 0.01
            opacity: root.shown ? 1 : 0
            scale: root.shown ? 1 : 0.97

            // The pill unfolds downward as content grows
            Behavior on opacity {
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on height {
                NumberAnimation {
                    duration: 220
                    easing.type: Easing.OutQuart
                }
            }

            radius: Theme.radiusWindow
            clip: true
            // Solid monochrome card: 1px neutral border, no gradient/glass.
            // Opacity is clamped near-solid so text stays legible anywhere.
            color: Qt.rgba(Theme.card.r, Theme.card.g, Theme.card.b, Math.max(root.backgroundOpacity, 0.95))
            border.color: Theme.border
            border.width: 1

            // Indeterminate progress bar (skill: top-of-card, muted track /
            // foreground fill) — shown only while a request is in flight.
            Rectangle {
                id: progressTrack
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 2
                color: Theme.muted
                opacity: root.uiState === "loading" ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic } }

                Rectangle {
                    id: progressBar
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width * 0.35
                    height: 2
                    x: -width
                    color: Theme.foreground

                    SequentialAnimation on x {
                        running: progressTrack.opacity > 0.05
                        loops: Animation.Infinite
                        NumberAnimation {
                            from: -progressBar.width
                            to: progressTrack.width
                            duration: 1150
                            easing.type: Easing.InOutQuad
                        }
                    }
                }
            }

            // Content
            ColumnLayout {
                id: cardContent

                // Pill inner zone:
                // 64 total = 14 top + 34 input + 16 bottom
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.topMargin: 14
                anchors.leftMargin: 14
                anchors.rightMargin: 14

                spacing: 10

                // Input row — collapsed (hidden) while a response is shown
                Item {
                    id: inputRow
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? 34 : 0
                    Behavior on Layout.preferredHeight {
                        NumberAnimation { duration: 220; easing.type: Easing.OutQuart }
                    }
                    visible: root.uiState === "input" || root.uiState === "loading"
                    clip: true

                    opacity: root.uiState === "input" ? 1 : 0.35
                    Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.InCubic } }

                    InputPill {
                        id: inputPill
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        placeholderText: root.followUpMode
                            ? "What would you like to verify?"
                            : (root.imageAttached
                                ? "Ask about this image…"
                                : "What would you like explained?")
                        onSubmit: function (q) { root.submit(q) }
                        onPasteImageRequested: backend.attachImage()

                        Keys.onEscapePressed: function (event) {
                            event.accepted = true;
                            root.dismiss();
                        }
                    }
                }

                // Clipboard-image attachment row: chip showing the attached
                // image (click ✕ to detach), an "Attaching…" state, or the
                // last attach error. Neutral fills only, like the hint chip.
                Item {
                    Layout.fillWidth: true
                    readonly property bool showAttach: root.imageAttached || root.imageAttaching || root.attachError !== ""
                    Layout.preferredHeight: showAttach ? 26 : 0
                    Behavior on Layout.preferredHeight {
                        NumberAnimation { duration: 220; easing.type: Easing.OutQuart }
                    }
                    visible: showAttach
                    clip: true

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(attachRow.implicitWidth + 20, parent.width - 8)
                        height: 24
                        radius: Theme.radiusControl
                        color: Theme.muted
                        border.color: Theme.border
                        border.width: 1

                        Row {
                            id: attachRow
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.attachError !== "" ? root.attachError
                                    : (root.imageAttaching ? "Attaching image…" : root.imageLabel)
                                color: root.attachError !== "" ? Theme.foreground : Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMeta
                                elide: Text.ElideRight
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: root.imageAttached || root.attachError !== ""
                                text: "\u2715"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMeta
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            enabled: root.imageAttached || root.attachError !== ""
                            onClicked: {
                                if (root.attachError !== "") root.attachError = "";
                                else backend.detachImage();
                            }
                        }
                    }
                }

                // Loading row (height-animating wrapper)
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? 22 : 0
                    visible: root.uiState === "loading"

                    Behavior on Layout.preferredHeight {
                        NumberAnimation { duration: 220; easing.type: Easing.OutQuart }
                    }

                    // Spinner-equivalent + verb (skill: never spin silently).
                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8

                        AnimatedDots {
                            anchors.verticalCenter: parent.verticalCenter
                            running: parent.visible
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Thinking…"
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMeta
                        }
                    }
                }

                ResponsePanel {
                    id: responsePanel
                    Layout.fillWidth: true
                    visible: root.uiState === "response" || root.uiState === "error"
                    text: root.streamedText
                    question: root.lastQuestion
                    hasError: root.uiState === "error"
                    isStreaming: root.uiState === "response" && root.busy
                    footerLabel: root.modelLabel

                    onCopyRequested: root.copyAnswer()
                    onRetryRequested: root.resubmit()
                    onFollowUp: root.resetToInput()
                }
            }
        }
    }

    // ───────────────────────── resident Rust companion ─────────────────────────
    QtObject {
        id: backend
        property string pendingId: ""
        property int requestSerial: 0
        readonly property string backendPath: {
            var configured = Quickshell.env("QUICKASK_BACKEND");
            return configured && configured.length > 0
                ? configured
                : Quickshell.shellPath("../backend/quickask-backend");
        }

        function ask(q) {
            if (pendingId !== "") cancel();
            requestSerial += 1;
            pendingId = "req_" + requestSerial;
            if (!backendProcess.running) backendProcess.running = true;
            backendProcess.write(JSON.stringify({
                type: "ask",
                request_id: pendingId,
                question: q
            }) + "\n");
        }

        function attachImage() {
            if (root.busy) return;
            root.imageAttaching = true;
            root.attachError = "";
            root.pendingTextPaste = true;
            if (!backendProcess.running) backendProcess.running = true;
            backendProcess.write(JSON.stringify({ type: "attach_image" }) + "\n");
        }

        function detachImage() {
            root.imageAttached = false;
            root.imageLabel = "";
            root.imageAttaching = false;
            root.pendingTextPaste = false;
            if (backendProcess.running)
                backendProcess.write(JSON.stringify({ type: "detach_image" }) + "\n");
        }

        function formatAttached(mimeType, sizeBytes) {
            var kind = String(mimeType || "image").replace("image/", "").toUpperCase();
            // size_bytes is the base64 length on the wire; raw ≈ 3/4 of it.
            var raw = Math.round((Number(sizeBytes) || 0) * 0.75);
            var size = raw >= 1024 * 1024
                ? (raw / (1024 * 1024)).toFixed(1) + " MB"
                : Math.max(1, Math.round(raw / 1024)) + " KB";
            return kind + " · " + size;
        }

        function cancel() {
            if (pendingId !== "") {
                backendProcess.write(JSON.stringify({
                    type: "cancel",
                    request_id: pendingId
                }) + "\n");
                pendingId = "";
            }
        }

        function handleLine(line) {
            var event;
            try {
                event = JSON.parse(line);
            } catch (error) {
                console.warn("quickask: ignored malformed backend event");
                return;
            }
            if (event && event.type === "ready") {
                root.overlayWidth = Math.max(360, Number(event.width) || Theme.pillWidth);
                root.topOffset = Math.max(0, Number(event.top_offset) || Theme.topOffset);
                root.backgroundOpacity = Math.max(0.95, Math.min(1.0, Number(event.background_opacity) || Theme.backgroundOpacity));
                if (event.model) root.modelLabel = String(event.model).replace("gemini-", "");
                return;
            }
            if (event && event.type === "image_attached") {
                root.imageAttaching = false;
                root.pendingTextPaste = false;
                root.attachError = "";
                root.imageAttached = true;
                root.imageLabel = formatAttached(event.mime_type, event.size_bytes);
                inputPill.takeFocus();
                return;
            }
            if (event && event.type === "image_error") {
                root.imageAttaching = false;
                var noImage = event.no_image === true;
                root.pendingTextPaste = false;
                if (noImage && root.uiState === "input") {
                    // Ctrl+V with no image on the clipboard: plain text paste.
                    inputPill.pasteText();
                } else if (!noImage) {
                    root.attachError = event.message || "Couldn't attach that image.";
                }
                return;
            }
            if (event && event.type === "image_detached") {
                root.imageAttached = false;
                root.imageLabel = "";
                root.imageAttaching = false;
                return;
            }
            if (!event || event.request_id !== pendingId) return;

            if (event.type === "chunk") {
                if (root.uiState === "loading") root.uiState = "response";
                root.streamedText += event.text || "";
            } else if (event.type === "completed") {
                pendingId = "";
                if (root.uiState === "loading") root.uiState = "response";
            } else if (event.type === "error") {
                pendingId = "";
                root.streamedText = event.message || "Couldn't reach Gemini. Try again.";
                root.uiState = "error";
            }
        }

        function copyToClipboard(t) {
            Quickshell.execDetached(["wl-copy", "--", t]);
        }
    }

    Process {
        id: backendProcess

        command: [backend.backendPath]
        running: true
        stdinEnabled: true

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function (line) { backend.handleLine(line) }
        }

        stderr: SplitParser {
            splitMarker: "\n"
            onRead: function (line) {
                // Backend diagnostics intentionally stay on stderr. Quickshell
                // forwards them to its own log, never to the UI.
                if (line.trim() !== "") console.warn("quickask backend: " + line);
            }
        }

        onExited: function (exitCode, exitStatus) {
            if (root.shown && backend.pendingId !== "") {
                backend.pendingId = "";
                root.streamedText = "QuickAsk stopped unexpectedly. Try again.";
                root.uiState = "error";
            }
        }
    }

    // ───────────────────────── IPC: `qs ipc call quickask toggle` ─────────────────────────
    IpcHandler {
        target: "quickask"

        function toggle() {
            if (root.shown) root.dismiss();
            else root.showOverlay();
        }
        function summon() {
            if (!root.shown) root.showOverlay();
        }
        function hideOverlay() {
            if (root.shown) root.dismiss();
        }
        function demo() {
            root.showOverlay();
            root.submit("What is eventual consistency?");
        }
    }
}
