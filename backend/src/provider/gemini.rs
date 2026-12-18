//! Gemini streaming provider.
//!
//! Talks to the Gemini REST API directly:
//!   POST https://generativelanguage.googleapis.com/v1beta/models/{model}:streamGenerateContent?alt=sse
//!
//! Auth is sent as the `x-goog-api-key` header. The SSE body is a sequence of
//! `data: {...}` frames, each a `GenerateContentResponse` JSON. One SSE frame
//! is NOT one answer; text deltas must be accumulated across frames.

use async_trait::async_trait;
use futures_util::StreamExt;
use reqwest::header::{HeaderValue, CONTENT_TYPE};
use serde_json::{json, Value};
use tokio::sync::mpsc;
use tokio_util::sync::CancellationToken;

use crate::config::Ai;
use crate::error::AppError;
use crate::provider::{failed_event, AIProvider, AttachedImage, StreamEvent, SYSTEM_INSTRUCTION};

const API_BASE: &str = "https://generativelanguage.googleapis.com/v1beta/models";

pub struct GeminiProvider {
    http: reqwest::Client,
    pub model: String,
    temperature: f32,
    max_output_tokens: u32,
    timeout: std::time::Duration,
    api_key: String,
}

impl GeminiProvider {
    pub fn new(ai: &Ai, api_key: String) -> Self {
        let http = reqwest::Client::builder()
            // streaming SSE: no reqwest-level timeouts; we manage deadlines ourselves
            .build()
            .expect("reqwest client");
        GeminiProvider {
            http,
            model: ai.model.clone(),
            temperature: ai.temperature,
            max_output_tokens: ai.max_output_tokens,
            timeout: std::time::Duration::from_secs(ai.timeout_seconds.max(5)),
            api_key,
        }
    }

    fn request_body(&self, question: &str, image: Option<&AttachedImage>) -> Value {
        let mut parts: Vec<Value> = Vec::new();
        if let Some(img) = image {
            parts.push(json!({
                "inlineData": {
                    "mimeType": img.mime_type,
                    "data": img.data_base64
                }
            }));
        }
        parts.push(json!({ "text": question }));
        json!({
            "systemInstruction": {
                "parts": [{ "text": SYSTEM_INSTRUCTION }]
            },
            "contents": [{
                "role": "user",
                "parts": parts
            }],
            "generationConfig": {
                "temperature": self.temperature,
                "maxOutputTokens": self.max_output_tokens
            }
        })
    }

    /// Send the request. On a pre-connection transport failure the connect is
    /// retried exactly once (the only case where a blind retry is safe).
    async fn send_request(&self, body: &Value) -> Result<reqwest::Response, AppError> {
        let url = format!("{API_BASE}/{}:streamGenerateContent?alt=sse", self.model);
        let key_header =
            HeaderValue::from_str(&self.api_key).map_err(|_| AppError::InvalidApiKey)?;

        let read_body = || {
            self.http
                .post(&url)
                .header("x-goog-api-key", key_header.clone())
                .header(CONTENT_TYPE, "application/json")
                .header("accept", "text/event-stream")
                .body(serde_json::to_vec(body).expect("serializable"))
                .send()
        };

        match read_body().await {
            Ok(resp) => Ok(resp),
            Err(e) if e.is_connect() || e.is_timeout() => read_body()
                .await
                .map_err(|e2| AppError::Network(format!("{e2}"))),
            Err(e) => Err(AppError::Network(format!("{e}"))),
        }
    }
}

#[async_trait]
impl AIProvider for GeminiProvider {
    async fn stream_answer(
        &self,
        question: String,
        image: Option<AttachedImage>,
        tx: mpsc::Sender<StreamEvent>,
        cancel: CancellationToken,
    ) {
        if self.api_key.trim().is_empty() {
            let _ = tx.send(failed_event(AppError::MissingApiKey)).await;
            return;
        }

        let body = self.request_body(&question, image.as_ref());
        let deadline = tokio::time::Instant::now() + self.timeout;

        let response = tokio::select! {
            r = self.send_request(&body) => r,
            _ = tokio::time::sleep_until(deadline) => {
                let _ = tx.send(failed_event(AppError::Timeout)).await;
                return;
            }
            _ = cancel.cancelled() => return,
        };
        let response = match response {
            Ok(r) => r,
            Err(e) => {
                let _ = tx.send(failed_event(e)).await;
                return;
            }
        };

        let status = response.status();
        if !status.is_success() {
            let code = status.as_u16();
            let body_text = response.text().await.unwrap_or_default();
            let err = match code {
                401 | 403 => AppError::InvalidApiKey,
                429 => AppError::RateLimited,
                c if (500..600).contains(&c) => {
                    eprintln!(
                        "quickask: gemini http {c} ({})",
                        short_reason(&body_text, 200)
                    );
                    AppError::ServerStatus(c)
                }
                _ => {
                    let reason = short_reason(&body_text, 200);
                    if reason.to_ascii_lowercase().contains("block")
                        || reason.to_ascii_lowercase().contains("safety")
                    {
                        AppError::ContentBlocked
                    } else {
                        eprintln!("quickask: gemini http {code}: {reason}");
                        AppError::Protocol(reason)
                    }
                }
            };
            let _ = tx.send(failed_event(err)).await;
            return;
        }

        let _ = tx.send(StreamEvent::Started).await;

        let mut buffer = String::new();
        let mut accumulated = String::new();
        let mut model_version: Option<String> = None;
        let mut saw_finish = false;

        let mut stream = response.bytes_stream();
        loop {
            // Await the next network frame (or timeout / cancellation).
            let bytes = match tokio::select! {
                c = stream.next() => c,
                _ = tokio::time::sleep_until(deadline) => {
                    let _ = tx.send(failed_event(AppError::Timeout)).await;
                    return;
                }
                _ = cancel.cancelled() => return,
            } {
                Some(Ok(b)) => b,
                Some(Err(e)) => {
                    let err = if accumulated.is_empty() && e.is_timeout() {
                        // mid-stream inactivity beyond deadline → timeout semantics only if NOTHING arrived
                        AppError::Timeout
                    } else {
                        AppError::Network(format!("{e}"))
                    };
                    let _ = tx.send(failed_event(err)).await;
                    return;
                }
                None => break, // stream ended without finishReason
            };
            buffer.push_str(&String::from_utf8_lossy(&bytes));

            // Extract every complete SSE frame now sitting in the buffer.
            while let Some((frame, next_start)) = next_frame(&buffer) {
                buffer.drain(..next_start);
                let payload = parse_sse_frame(&frame);
                if payload.is_empty() {
                    continue;
                }
                let v = match serde_json::from_str::<Value>(&payload) {
                    Ok(v) => v,
                    Err(e) => {
                        eprintln!(
                            "quickask: bad sse payload: {e} ({:.80})",
                            short_reason(&payload, 80)
                        );
                        continue;
                    }
                };
                if model_version.is_none() {
                    model_version = v
                        .get("modelVersion")
                        .and_then(|m| m.as_str())
                        .map(String::from);
                }
                if extract_safety_block(&v) {
                    let _ = tx.send(failed_event(AppError::ContentBlocked)).await;
                    return;
                }
                let delta = extract_text_delta(&v);
                if !delta.is_empty() {
                    accumulated.push_str(&delta);
                    if tx.send(StreamEvent::Chunk { text: delta }).await.is_err() {
                        return; // frontend went away
                    }
                }
                if extract_finish_reason(&v).is_some_and(|r| r != "CONTINUATION") {
                    saw_finish = true;
                    break;
                }
            }
            if saw_finish || cancel.is_cancelled() {
                break;
            }
        }

        if !saw_finish && !cancel.is_cancelled() {
            if accumulated.is_empty() {
                let _ = tx
                    .send(failed_event(AppError::Protocol("empty stream".into())))
                    .await;
                return;
            }
            eprintln!("quickask: stream ended without finishReason; keeping partial answer");
        }

        let _ = tx.send(StreamEvent::Completed { model_version }).await;
    }
}

// ─────────────────────────── SSE / JSON helpers ───────────────────────────

/// Find the next complete SSE frame in `buffer`.
/// Returns `(frame, index_after_frame)` or None if no complete frame exists.
/// Handles both `\n\n` and `\r\n\r\n` separators, whichever comes first.
pub fn next_frame(buffer: &str) -> Option<(String, usize)> {
    let lf = buffer.find("\n\n");
    let crlf = buffer.find("\r\n\r\n");
    match (lf, crlf) {
        (Some(l), Some(c)) => {
            if c < l {
                Some((buffer[..c].to_string(), c + 4))
            } else {
                Some((buffer[..l].to_string(), l + 2))
            }
        }
        (Some(l), None) => Some((buffer[..l].to_string(), l + 2)),
        (None, Some(c)) => Some((buffer[..c].to_string(), c + 4)),
        (None, None) => {
            // A trailing "\n" here means the data line itself ended but the
            // blank line hasn't arrived yet; keep buffering.
            None
        }
    }
}

/// Extract the `data:` payload of an SSE frame.
pub fn parse_sse_frame(frame: &str) -> String {
    let mut out = String::new();
    for line in frame.lines() {
        if let Some(rest) = line.strip_prefix("data:") {
            if !out.is_empty() {
                out.push('\n');
            }
            out.push_str(rest.trim_start());
        }
    }
    out
}

/// Concatenate all non-thought text parts of the first candidate.
pub fn extract_text_delta(v: &Value) -> String {
    let mut out = String::new();
    if let Some(parts) = v
        .get("candidates")
        .and_then(|c| c.as_array())
        .and_then(|c| c.first())
        .and_then(|c| c.get("content"))
        .and_then(|c| c.get("parts"))
        .and_then(|p| p.as_array())
    {
        for part in parts {
            if part.get("thought").and_then(|t| t.as_bool()) == Some(true) {
                continue;
            }
            if let Some(text) = part.get("text").and_then(|t| t.as_str()) {
                out.push_str(text);
            }
        }
    }
    out
}

pub fn extract_finish_reason(v: &Value) -> Option<&str> {
    v.get("candidates")
        .and_then(|c| c.as_array())
        .and_then(|c| c.first())
        .and_then(|c| c.get("finishReason"))
        .and_then(|f| f.as_str())
}

fn extract_safety_block(v: &Value) -> bool {
    v.get("promptFeedback")
        .and_then(|p| p.get("blockReason"))
        .is_some_and(|b| !b.is_null())
}

/// Best-effort human reason from an error body, bounded in length.
fn short_reason(body: &str, max: usize) -> String {
    let text = serde_json::from_str::<Value>(body)
        .ok()
        .and_then(|j| {
            j.pointer("/error/message")
                .and_then(|m| m.as_str())
                .map(String::from)
        })
        .unwrap_or_else(|| body.to_string());
    text.chars().take(max).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sse_frame_parse() {
        assert_eq!(parse_sse_frame("data: {\"a\":1}\r\n\r\n"), "{\"a\":1}");
        assert_eq!(parse_sse_frame("data: {\"x\":1}\n\n"), "{\"x\":1}");
        assert_eq!(
            parse_sse_frame("event: chunk\ndata: {\"z\":1}"),
            "{\"z\":1}"
        );
    }

    #[test]
    fn next_frame_both_separators() {
        assert_eq!(
            next_frame("data: x\r\n\r\nrest"),
            Some(("data: x".to_string(), 11))
        );
        assert_eq!(
            next_frame("data: x\n\nrest"),
            Some(("data: x".to_string(), 9))
        );
        // CRLF wins when earliest
        assert_eq!(
            next_frame("data: a\r\n\r\nENDdata: b\n\nmore"),
            Some(("data: a".to_string(), 11))
        );
        assert_eq!(next_frame("data: x"), None);
    }

    #[test]
    fn text_delta_skips_thoughts() {
        let v: Value = serde_json::json!({
            "candidates": [{
                "content": { "parts": [
                    { "text": "hidden thought", "thought": true },
                    { "text": "visible" }
                ]}
            }]
        });
        assert_eq!(extract_text_delta(&v), "visible");
    }

    #[test]
    fn finish_and_safety() {
        let v: Value = serde_json::json!({"candidates":[{"finishReason":"STOP"}]});
        assert_eq!(extract_finish_reason(&v), Some("STOP"));
        let blocked: Value = serde_json::json!({"promptFeedback": {"blockReason": "SAFETY"}});
        assert!(extract_safety_block(&blocked));
        assert!(!extract_safety_block(&v));
    }

    #[test]
    fn request_body_shape() {
        let ai = crate::config::Ai::default();
        let p = GeminiProvider::new(&ai, "k".into());
        let b = p.request_body("why?", None);
        assert_eq!(b["contents"][0]["role"], "user");
        assert_eq!(b["contents"][0]["parts"][0]["text"], "why?");
        assert_eq!(b["generationConfig"]["maxOutputTokens"], 300);
        assert!(b["systemInstruction"]["parts"][0]["text"]
            .as_str()
            .map(|s| s.contains("concise"))
            .unwrap_or(false));
    }

    #[test]
    fn request_body_with_image() {
        let ai = crate::config::Ai::default();
        let p = GeminiProvider::new(&ai, "k".into());
        let img = AttachedImage {
            mime_type: "image/png".into(),
            data_base64: "aGVsbG8=".into(),
        };
        let b = p.request_body("describe it", Some(&img));
        let parts = b["contents"][0]["parts"].as_array().unwrap();
        assert_eq!(parts.len(), 2);
        assert_eq!(parts[0]["inlineData"]["mimeType"], "image/png");
        assert_eq!(parts[0]["inlineData"]["data"], "aGVsbG8=");
        assert_eq!(parts[1]["text"], "describe it");
    }
}
