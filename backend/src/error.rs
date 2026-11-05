//! Application error types. Every error maps to a short, human-friendly
//! message that is safe to show in the UI (no API keys, no raw payloads).

use std::fmt;

#[derive(Debug)]
pub enum AppError {
    /// No API key could be found.
    MissingApiKey,
    /// The API rejected the key (HTTP 4xx with auth reason).
    InvalidApiKey,
    /// Too many requests (HTTP 429).
    RateLimited,
    /// The model is overloaded or another 5xx happened.
    ServerStatus(u16),
    /// Soft block: prompt or response was filtered by safety settings.
    ContentBlocked,
    /// The request did not finish within the configured timeout.
    Timeout,
    /// Connection, TLS or DNS level failure.
    Network(String),
    /// The SSE stream ended unexpectedly or contained unusable data.
    Protocol(String),
}

impl fmt::Display for AppError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let msg = match self {
            AppError::MissingApiKey => {
                "No Gemini API key found. Set GEMINI_API_KEY or add api_key to credentials."
            }
            AppError::InvalidApiKey => "Gemini rejected the API key. Check it and try again.",
            AppError::RateLimited => "Gemini rate limit reached. Wait a moment and try again.",
            AppError::ServerStatus(_) => "Gemini is momentarily unavailable. Try again shortly.",
            AppError::ContentBlocked => {
                "Gemini couldn't answer that. Try rephrasing your question."
            }
            AppError::Timeout => "The answer took too long. Check your connection and retry.",
            AppError::Network(m) => {
                if m.contains("dns error") || m.contains("connect") {
                    "Couldn't reach Gemini. Check your connection and try again."
                } else {
                    "Connection to Gemini failed. Try again."
                }
            }
            AppError::Protocol(_) => "Gemini returned an unexpected response.",
        };
        f.write_str(msg)
    }
}

impl std::error::Error for AppError {}

impl AppError {
    /// Extra detail for stderr diagnostics only. Never contains secrets.
    pub fn detail(&self) -> Option<String> {
        match self {
            AppError::ServerStatus(code) => Some(format!("http status {code}")),
            AppError::Network(m) => Some(m.clone()),
            AppError::Protocol(m) => Some(m.clone()),
            AppError::InvalidApiKey => Some("authentication failed (http 4xx)".to_string()),
            _ => None,
        }
    }
}
