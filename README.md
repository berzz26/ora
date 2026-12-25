# oRa

oRa is a little ask-box that floats at the top of your screen while you work in Omarchy. Press `SUPER+A` from anywhere, type a quick question — what a word means, why an error message says that, how a line of code works — and a short answer appears within a couple of seconds. Press `Esc` and it's gone: nothing is saved, there's no history or account, and every time you summon it, it starts completely fresh. You can also paste an image from your clipboard with `Ctrl+V` — a screenshot of an error, a diagram, anything — and ask about it, or just press `Enter` with no question to have it described. Drag across any answer to select part of it (it copies automatically), or use the Copy button / `Ctrl+C` for the whole thing. Answers come from Google's Gemini API using your own API key.


<table>
  <tr>
    <td><img src="https://github.com/user-attachments/assets/cc2c866f-847b-44ab-b082-4ca8a97b152b" width="500"></td>
    <td><img src="https://github.com/user-attachments/assets/c1d65d6e-6fdc-4307-a548-30e7dcab395b" width="500"></td>
  </tr>
</table>

## Resource usage

Measured on the author's machine (AMD Ryzen 5 5600H, 16 GB RAM, Quickshell 0.3.1, 2026-12-25). Two processes run the whole time: the Quickshell UI and the Rust backend. Memory is reported as **PSS** (proportional set size — your fair share of shared libraries), summed across both processes; RSS is shown for reference.

| Metric | Idle (overlay hidden) | While running a query |
| --- | --- | --- |
| Total RAM (PSS, both processes) | ~142 MB | ~155 MB peak |
| Quickshell UI (QML) — PSS | 139.5 MB | 150–153 MB peak |
| Rust backend — PSS | 2.3 MB | 2.4 MB peak |
| Total RSS (for reference) | ~265 MB | ~279 MB peak |
| CPU | ~0% (zero CPU ticks in an 8 s window, both processes) | UI ~0.4 s CPU per query (rendering/streaming); backend <0.01 s |
| Threads | 20 (17 UI + 3 backend) | 27 (24 UI + 3 backend) |
| Answer latency | — | First text ~3.6 s, complete ~4.1 s (short answer, network included) |
| Disk (installed) | 2.7 MB total; backend binary 2.6 MB | — |

Notes:

- In plain terms: sitting idle, oRa costs effectively nothing in CPU and about 140 MB of RAM — almost all of it the Quickshell/QML process, which has to stay resident to appear instantly on `SUPER+A`. The Rust backend is tiny (~2 MB). Answering a query adds roughly 10–15 MB temporarily (the window, text layout, and streaming buffers) and under half a second of CPU.
- PSS vs RSS: Quickshell maps ~154 MB of shared Qt libraries, most of which are shared with the Omarchy bar's own Quickshell instance. RSS counts all of that against oRa; PSS counts only the fractional share, so PSS is the honest number. The systemd cgroup agrees: ~129 MiB current, ~142 MiB peak since service start.
- Latency is dominated by the network round-trip to Google, not local processing.

## Architecture

```text
Hyprland SUPER+A
        │ qs ipc call ora toggle
        ▼
Quickshell layer-shell overlay
        │ JSON lines over stdin/stdout
        ▼
Rust companion → Gemini streamGenerateContent (SSE)
        │ started / chunk / completed / error
        ▼
QML state machine and response panel
```

The QML `Process` is created once when the shell starts. Rust keeps one active request at a time, cancels it when dismissed or superseded, and tags every output event with a request ID so stale chunks cannot overwrite a new interaction. Rust diagnostics go to stderr; stdout is protocol-only.

## Requirements

- Omarchy / Hyprland on Wayland
- Quickshell 0.3.x or newer with `Quickshell.Wayland`, `Quickshell.Io`, and `Quickshell.Hyprland`
- Rust and Cargo
- `wl-copy` for the copy action
- A Gemini API key

The implementation was developed against Quickshell `0.3.1` and Rust `1.99.0` in this workspace. Quickshell API names were checked against the installed QML type metadata; the environment used for the check did not expose a usable Wayland socket, so the final visual check must be performed inside the running Omarchy session.

## Build and development run

From the directory containing this README:

```bash
cargo build --manifest-path backend/Cargo.toml --release
ORA_BACKEND="$PWD/backend/target/release/ora-backend" \
  qs --no-duplicate -p "$PWD/shell/shell.qml"
```

The environment variable is useful for a source checkout because the installed layout is different. The installed layout is resolved automatically as `../backend/ora-backend` relative to the copied shell directory.

## API key and configuration

Use either:

```bash
export GEMINI_API_KEY='your-key'
```

or put this in `~/.config/ora/credentials` and keep the file private:

```toml
api_key = "your-key"
```

The backend checks the environment first, then the credential file. It never prints the key or includes it in a frontend event. Copy `config/config.example.toml` to `~/.config/ora/config.toml` to change the model, timeout, token cap, or appearance defaults. The default model is `gemini-2.5-flash-lite`.

Gemini's REST streaming endpoint is used as documented by Google: `POST /v1beta/models/{model}:streamGenerateContent?alt=sse`, with `x-goog-api-key`, `systemInstruction`, `contents`, and `generationConfig`. The parser handles fragmented network reads, multiple SSE frames, multiple text parts, finish reasons, safety blocks, timeouts, disconnects, and cancellation.

## Install

```bash
./scripts/install.sh
```

The installer is repeatable. It checks for `qs`, `hyprctl`, and `cargo`, builds the backend, copies files under `~/.local/share/ora`, creates `~/.config/ora`, preserves an existing config, installs a user systemd unit, and enables or restarts that unit when `systemctl --user` is available. It does not modify Hyprland configuration or delete credentials. Upgrading from the pre-rename QuickAsk layout (`~/.config/quickask`) migrates `config.toml` and `credentials` into `~/.config/ora` and retires the old `quickask.service`; the legacy copies are left in place for you to remove.

To remove the installed binaries and service:

```bash
./scripts/uninstall.sh
```

Uninstall preserves `~/.config/ora/config.toml` and `credentials`. Remove those separately only if you want to erase local configuration and the API key.

## Hyprland shortcut

Omarchy stores personal bindings in `~/.config/hypr/bindings.lua`. Add this line:

```lua
o.bind("SUPER + A", "oRa", "qs ipc call ora toggle")
```

If `SUPER + A` is already used, inspect it first with `omarchy menu keybindings --print`, unbind the old action, and then add the oRa binding. Reload and validate without resetting the rest of the Omarchy configuration:

```bash
hyprctl reload
hyprctl configerrors
```

The equivalent raw Hyprland binding, for non-Omarchy configs, is:

```ini
bind = SUPER, A, exec, qs ipc call ora toggle
```

## Appearance

The overlay uses a strict monochrome (Vercel-style) palette defined in `shell/Theme.qml`: pure neutral grays (`#0a0a0a` canvas, `#101010` card, `#fafafa` foreground, `#262626` 1px borders), small radii (12px card, 6px controls), no gradients, and no glass/blur treatment. State is shown with fill, border, and label (e.g. an inverted solid badge for errors), never color. There is no accent color to configure; legacy `accent_color` / `blur_enabled` keys in existing configs are ignored. Compositor blur rules for the `ora-overlay` namespace are therefore unnecessary (and not recommended).

## IPC protocol

QML to Rust:

```json
{"type":"ask","request_id":"req_1","question":"What is eventual consistency?"}
{"type":"cancel","request_id":"req_1"}
{"type":"attach_image"}
{"type":"detach_image"}
```

Rust to QML:

```json
{"type":"started","request_id":"req_1"}
{"type":"chunk","request_id":"req_1","text":"..."}
{"type":"completed","request_id":"req_1","model_version":"..."}
{"type":"error","request_id":"req_1","message":"..."}
{"type":"image_attached","mime_type":"image/png","size_bytes":1234}
{"type":"image_detached"}
{"type":"image_error","message":"...","no_image":true}
```

## Clipboard images

Press `Ctrl+V` in the input (or in a response, to start a follow-up) to attach an image from the Wayland clipboard (`wl-paste`). The backend reads PNG/JPEG/WebP/GIF (max 10 MB), base64-encodes it, and sends it as Gemini `inlineData` alongside your question — type a question about the image, or press `Enter` with no text to have it described. An attach chip (`PNG · 1.2 MB ✕`) shows the attachment; click it to detach. If the clipboard holds no image, `Ctrl+V` falls back to a normal text paste. The image stays attached across retries and follow-ups until you detach it, paste a new one, or dismiss/re-summon the overlay. Text-only questions are unchanged.


## Verification performed

- `cargo fmt --manifest-path backend/Cargo.toml`
- `cargo test --manifest-path backend/Cargo.toml` — 11 tests pass
- Release build succeeds with `cargo build --manifest-path backend/Cargo.toml --release`
- Missing-key JSONL smoke test returns a concise error event and does not expose credentials
- Quickshell 0.3.1 installed API inspection confirms `PanelWindow`, `WlrLayershell`, `Process`, `SplitParser`, and `IpcHandler` properties used here
- QML launch was attempted in this non-Wayland container; it was blocked by the missing display/socket, before a live surface could be rendered

## Current limitations

- A real Gemini request requires a configured key and network access; this environment had no key, so a live API stream was not sent.
- Visual, clipboard, shortcut, multi-monitor, and idle RSS/CPU measurements still need to be run inside the user’s actual Omarchy session.
- Markdown rendering is intentionally lightweight and supports only the small inline/bullet subset implemented by `ResponsePanel.qml`.
- Voice, selected-text context, text-to-speech, and additional providers are not implemented. Clipboard images are supported (see above); file drag-and-drop is not.
