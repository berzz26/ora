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
        uiState = "input";
        shown = true;
        Qt.callLater(inputPill.takeFocus);
    }

    function dismiss() {
        if (!shown) return;
        if (busy) backend.cancel();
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
        if (q === "" || busy) return;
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
                : Theme.pillHeight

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
            color: Qt.rgba(Theme.bgBase.r, Theme.bgBase.g, Theme.bgBase.b, Math.max(root.backgroundOpacity, 0.975))
            border.color: Qt.rgba(1, 1, 1, 0.18)
            border.width: 1

            // Ambient tint, top-lit
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(0.72, 0.69, 1.0, 0.05) }
                    GradientStop { position: 0.55; color: Qt.rgba(1, 1, 1, 0.01) }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.06) }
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
                            : "What would you like explained?"
                        onSubmit: function (q) { root.submit(q) }

                        Keys.onEscapePressed: function (event) {
                            event.accepted = true;
                            root.dismiss();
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

                    AnimatedDots {
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        running: parent.visible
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
                root.backgroundOpacity = Math.max(0.55, Math.min(1.0, Number(event.background_opacity) || Theme.backgroundOpacity));
                if (event.model) root.modelLabel = String(event.model).replace("gemini-", "");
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
