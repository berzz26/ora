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
use provider::{AIProvider, StreamEvent};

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
                        tokio::spawn(async move {
                            prov.stream_answer(question, ev_tx, done_token).await;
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
