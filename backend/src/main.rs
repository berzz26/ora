//! quickask backend — companion process for the Quickshell overlay.
//!
//! Speaks JSONL on stdin/stdout, streams Gemini answers, cancels in-flight
//! requests, and emits nothing to stdout but protocol events.
//! Diagnostics go to stderr only. Exits on stdin EOF (parent process gone).

mod config;
mod error;
mod ipc;
mod provider;

use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio_util::sync::CancellationToken;

use config::{config_path, Settings};
use ipc::IpcCommand;
use provider::{AttachedImage, AIProvider, StreamEvent};

fn main() {
    let settings = Settings::load();
    let provider = init_provider(&settings);

    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("tokio runtime");

    runtime.block_on(ipc_loop(provider, &settings));
    eprintln!("quickask: backend stopped");
}

fn init_provider(settings: &Settings) -> std::sync::Arc<dyn AIProvider + Send + Sync> {
    if !matches!(settings.ai.provider.as_str(), "gemini" | "") {
        eprintln!(
            "quickask: unknown provider {:?}, falling back to gemini",
            settings.ai.provider
        );
    }
    match read_api_key() {
        Some(key) => std::sync::Arc::new(provider::gemini::GeminiProvider::new(&settings.ai, key)),
        None => {
            let cfg_dir = dirs::config_dir().unwrap_or_default().join("quickask");
            eprintln!(
                "quickask: no API key. Set GEMINI_API_KEY, or put api_key = \"...\" in {}/credentials (chmod 600). Then restart this shell.",
                cfg_dir.display()
            );
            // Keep running: the UI must be able to surface a helpful error.
            std::sync::Arc::new(provider::gemini::GeminiProvider::new(
                &settings.ai,
                String::new(),
            ))
        }
    }
}

fn read_api_key() -> Option<String> {
    use std::os::unix::fs::PermissionsExt;

    // 1) Environment
    if let Ok(k) = std::env::var("GEMINI_API_KEY") {
        let t = k.trim().to_string();
        if !t.is_empty() {
            return Some(t);
        }
    }

    // 2) Credential file (best effort, warns if group/world readable)
    let path = dirs::config_dir()
        .unwrap_or_else(|| std::path::PathBuf::from("."))
        .join("quickask")
        .join("credentials");

    let text = std::fs::read_to_string(&path).ok()?;
    for line in text.lines() {
        let line = line.trim();
        let mut parts = line.splitn(2, '=');
        if parts.next().map(str::trim) == Some("api_key") {
            let value = parts
                .next()
                .unwrap_or("")
                .trim()
                .trim_matches('"')
                .trim()
                .to_string();
            if value.is_empty() {
                return None;
            }
            if let Ok(meta) = std::fs::metadata(&path) {
                let mode = meta.permissions().mode() & 0o777;
                if mode & 0o007 != 0 {
                    eprintln!(
                        "quickask: WARNING {path:?} is group/world readable (chmod 600 recommended)"
                    );
                }
            }
            eprintln!("quickask: using api key from {path:?}");
            return Some(value);
        }
    }
    None
}

struct Out {
    w: tokio::io::BufWriter<tokio::io::Stdout>,
}

impl Out {
    fn new() -> Self {
        Out {
            w: tokio::io::BufWriter::new(tokio::io::stdout()),
        }
    }
    async fn emit(&mut self, request_id: &str, ev: &StreamEvent) -> bool {
        let line = wrap_event(request_id, ev);
        self.emit_line(&line).await
    }
    async fn emit_raw(&mut self, value: &serde_json::Value) -> bool {
        self.emit_line(&value.to_string()).await
    }
    async fn emit_line(&mut self, line: &str) -> bool {
        if self.w.write_all(line.as_bytes()).await.is_err() {
            return false;
        }
        if self.w.write_all(b"\n").await.is_err() {
            return false;
        }
        self.w.flush().await.is_ok()
    }
}

/// Reads commands from stdin. At most one active request: a new `ask`
/// cancels the previous. Each request gets its own channel + generation
/// number so stale tokens can never reach stdout.
async fn ipc_loop(provider: std::sync::Arc<dyn AIProvider + Send + Sync>, settings: &Settings) {
    let mut lines = BufReader::new(tokio::io::stdin()).lines();
    let mut out = Out::new();

    let ready = serde_json::json!({
        "type": "ready",
        "width": settings.general.width,
        "top_offset": settings.general.top_offset,
        "background_opacity": settings.appearance.background_opacity,
        "model": settings.ai.model,
    });
    if !out.emit_raw(&ready).await {
        return;
    }
    if !out
        .emit_raw(&serde_json::json!({
            "type": "capture_state",
            "value": settings.capture.hide,
        }))
        .await
    {
        return;
    }

    let mut current: Option<(String, CancellationToken)> = None;
    // Image pasted from the clipboard (Ctrl+V in the UI). Retained across
    // asks so retries/follow-ups keep context; cleared on detach or
    // replaced by a new paste. The UI clears it on a fresh summon.
    let mut attached_image: Option<AttachedImage> = None;
    let generation = std::sync::Arc::new(std::sync::atomic::AtomicU64::new(0));
    let (done_tx, mut done_rx) = tokio::sync::mpsc::unbounded_channel::<(u64, String)>();

    loop {
        tokio::select! {
            Some((gen, request_id)) = done_rx.recv() => {
                use std::sync::atomic::Ordering;

                // A request can finish after it was superseded. Only clear the
                // active slot for the generation that is still current.
                if generation.load(Ordering::Acquire) == gen
                    && current.as_ref().is_some_and(|(id, _)| id == &request_id)
                {
                    current = None;
                }
            }
            line = lines.next_line() => {
                let line = match line {
                    Ok(Some(l)) => l,
                    Ok(None) => {
                        // Parent is gone: cancel everything, flush and exit.
                        if let Some((_, token)) = current.take() {
                            token.cancel();
                        }
                        let _ = out.w.flush().await;
                        tokio::time::sleep(std::time::Duration::from_millis(80)).await;
                        return;
                    }
                    Err(e) => {
                        eprintln!("quickask: stdin read error: {e}");
                        return;
                    }
                };
                let line = line.trim();
                if line.is_empty() {
                    continue;
                }
                match serde_json::from_str::<IpcCommand>(line) {
                    Ok(IpcCommand::Ask { request_id, question }) => {
                        use std::sync::atomic::Ordering;

                        // One question at a time: supersede whatever is running.
                        if let Some((old_id, token)) = current.take() {
                            eprintln!("quickask: superseding {old_id}");
                            token.cancel();
                        }
                        let gen = generation.fetch_add(1, Ordering::AcqRel) + 1;
                        let token = CancellationToken::new();
                        current = Some((request_id.clone(), token.clone()));

                        let (ev_tx, mut ev_rx) = tokio::sync::mpsc::channel::<StreamEvent>(64);
                        let prov = provider.clone();
                        let done = done_tx.clone();
                        let done_id = request_id.clone();
                        let done_token = token.clone();
                        let image = attached_image.clone();
                        tokio::spawn(async move {
                            prov.stream_answer(question, image, ev_tx, done_token).await;
                            let _ = done.send((gen, done_id));
                        });

                        // Forwarder: tag events with the request id, drop stale.
                        let mut writer = Out::new();
                        let gen_watch = generation.clone();
                        tokio::spawn(async move {
                            while let Some(ev) = ev_rx.recv().await {
                                let last = matches!(
                                    ev,
                                    StreamEvent::Completed { .. } | StreamEvent::Failed { .. }
                                );
                                if gen_watch.load(Ordering::Acquire) != gen {
                                    break; // superseded: swallow stale events
                                }
                                if !writer.emit(&request_id, &ev).await {
                                    break; // stdout closed
                                }
                                if last {
                                    break;
                                }
                            }
                        });
                    }
                    Ok(IpcCommand::AttachImage) => {
                    match read_clipboard_image().await {
                        Ok(img) => {
                            let size = img.data_base64.len();
                            let mime = img.mime_type.clone();
                            attached_image = Some(img);
                            // size_bytes is the base64 length (close enough for
                            // the UI label); decoding happens server-side.
                            let _ = out
                                .emit_raw(&serde_json::json!({
                                    "type": "image_attached",
                                    "mime_type": mime,
                                    "size_bytes": size,
                                }))
                                .await;
                        }
                        Err((msg, no_image)) => {
                            let _ = out
                                .emit_raw(&serde_json::json!({
                                    "type": "image_error",
                                    "message": msg,
                                    "no_image": no_image,
                                }))
                                .await;
                        }
                    }
                }
                Ok(IpcCommand::DetachImage) => {
                    attached_image = None;
                    let _ = out
                        .emit_raw(&serde_json::json!({ "type": "image_detached" }))
                        .await;
                }
                Ok(IpcCommand::SetCaptureHidden { value }) => {
                        match set_capture_hidden(value) {
                            Ok(()) => {
                                if !out
                                    .emit_raw(&serde_json::json!({
                                        "type": "capture_state",
                                        "value": value,
                                    }))
                                    .await
                                {
                                    return;
                                }
                            }
                            Err(e) => eprintln!("quickask: could not persist capture setting: {e}"),
                        }
                    }
                    Ok(IpcCommand::Cancel { request_id }) => {
                        if let Some((id, token)) = current.take() {
                            if id == request_id {
                                token.cancel();
                                eprintln!("quickask: cancelled {request_id}");
                            } else {
                                eprintln!("quickask: cancel ignored (active is {id})");
                                current = Some((id, token));
                            }
                        }
                    }
                    Err(_) => {
                        eprintln!("quickask: unparseable ipc line: {:.120}", line);
                    }
                }
            }
        }
    }
}

/// Image MIME types accepted from the clipboard, in preference order.
const CLIPBOARD_IMAGE_TYPES: &[&str] = &["image/png", "image/jpeg", "image/webp", "image/gif"];
/// Reject absurd clipboard payloads before base64-inflating them.
const MAX_IMAGE_BYTES: usize = 10 * 1024 * 1024;

/// Read an image off the Wayland clipboard with `wl-paste`.
/// Returns `(message, is_no_image)` on failure; `is_no_image` lets the UI
/// fall back to a plain text paste for Ctrl+V.
async fn read_clipboard_image() -> Result<AttachedImage, (String, bool)> {
    let types_out = tokio::process::Command::new("wl-paste")
        .args(["--list-types"])
        .output()
        .await
        .map_err(|e| (format!("wl-paste unavailable: {e}"), false))?;
    if !types_out.status.success() {
        return Err(("Couldn't read the clipboard.".into(), true));
    }
    let offered = String::from_utf8_lossy(&types_out.stdout);
    let mime = CLIPBOARD_IMAGE_TYPES
        .iter()
        .find(|t| offered.lines().any(|l| l.trim() == **t))
        .map(|t| t.to_string());
    let Some(wanted) = mime else {
        return Err((
            "No image on the clipboard — copy a screenshot or image first.".into(),
            true,
        ));
    };

    let img_out = tokio::process::Command::new("wl-paste")
        .args(["--type", &wanted, "--no-newline"])
        .output()
        .await
        .map_err(|e| (format!("wl-paste unavailable: {e}"), false))?;
    if !img_out.status.success() || img_out.stdout.is_empty() {
        return Err(("Couldn't read that image from the clipboard.".into(), false));
    }
    if img_out.stdout.len() > MAX_IMAGE_BYTES {
        return Err(("That image is too large to attach (max 10 MB).".into(), false));
    }
    // Trust magic bytes over the advertised type when they disagree.
    let mime_type = sniff_image_mime(&img_out.stdout).unwrap_or(wanted);
    Ok(AttachedImage {
        mime_type,
        data_base64: base64_encode(&img_out.stdout),
    })
}

/// Sniff an image MIME type from magic bytes.
fn sniff_image_mime(data: &[u8]) -> Option<String> {
    if data.len() >= 4 && data[..4] == [0x89, b'P', b'N', b'G'] {
        Some("image/png".into())
    } else if data.len() >= 3 && data[..3] == [0xFF, 0xD8, 0xFF] {
        Some("image/jpeg".into())
    } else if data.len() >= 4 && &data[..4] == b"GIF8" {
        Some("image/gif".into())
    } else if data.len() >= 12 && &data[..4] == b"RIFF" && &data[8..12] == b"WEBP" {
        Some("image/webp".into())
    } else {
        None
    }
}

/// Standard-alphabet base64 (no line wrapping). Kept dependency-free.
fn base64_encode(data: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let b = [chunk[0], *chunk.get(1).unwrap_or(&0), *chunk.get(2).unwrap_or(&0)];
        let n = ((b[0] as u32) << 16) | ((b[1] as u32) << 8) | b[2] as u32;
        out.push(TABLE[(n >> 18) as usize & 63] as char);
        out.push(TABLE[(n >> 12) as usize & 63] as char);
        out.push(if chunk.len() > 1 { TABLE[(n >> 6) as usize & 63] as char } else { '=' });
        out.push(if chunk.len() > 2 { TABLE[n as usize & 63] as char } else { '=' });
    }
    out
}

fn set_capture_hidden(value: bool) -> Result<(), Box<dyn std::error::Error>> {
    let mut cfg = Settings::load();
    cfg.capture.hide = value;
    std::fs::write(config_path(), toml::to_string_pretty(&cfg)?)?;
    Ok(())
}

fn wrap_event(request_id: &str, ev: &StreamEvent) -> String {
    use serde_json::{json, Value};
    let mut obj = serde_json::Map::<String, Value>::new();
    obj.insert("request_id".into(), json!(request_id));
    match ev {
        StreamEvent::Started => {
            obj.insert("type".into(), json!("started"));
        }
        StreamEvent::Chunk { text } => {
            obj.insert("type".into(), json!("chunk"));
            obj.insert("text".into(), json!(text));
        }
        StreamEvent::Completed { model_version } => {
            obj.insert("type".into(), json!("completed"));
            if let Some(mv) = model_version {
                obj.insert("model_version".into(), json!(mv));
            }
        }
        StreamEvent::Failed { message } => {
            obj.insert("type".into(), json!("error"));
            obj.insert("message".into(), json!(message));
        }
    }
    Value::Object(obj).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_known_vectors() {
        assert_eq!(base64_encode(b""), "");
        assert_eq!(base64_encode(b"f"), "Zg==");
        assert_eq!(base64_encode(b"fo"), "Zm8=");
        assert_eq!(base64_encode(b"foo"), "Zm9v");
        assert_eq!(base64_encode(b"foob"), "Zm9vYg==");
        assert_eq!(base64_encode(b"fooba"), "Zm9vYmE=");
        assert_eq!(base64_encode(b"foobar"), "Zm9vYmFy");
        assert_eq!(base64_encode(&[0x89, b'P', b'N', b'G']), "iVBORw==");
    }

    #[test]
    fn sniff_mime_magic() {
        assert_eq!(sniff_image_mime(&[0x89, b'P', b'N', b'G', 0]), Some("image/png".into()));
        assert_eq!(sniff_image_mime(&[0xFF, 0xD8, 0xFF, 0]), Some("image/jpeg".into()));
        assert_eq!(sniff_image_mime(b"GIF89a"), Some("image/gif".into()));
        let mut webp = b"RIFF".to_vec();
        webp.extend_from_slice(&[0, 0, 0, 0]);
        webp.extend_from_slice(b"WEBP");
        assert_eq!(sniff_image_mime(&webp), Some("image/webp".into()));
        assert_eq!(sniff_image_mime(b"plain text"), None);
        assert_eq!(sniff_image_mime(b""), None);
    }
}
