//! Provider abstraction. Intentionally tiny: one trait, one streaming event
//! type. Adding another provider later means implementing this trait only.

use async_trait::async_trait;
use tokio::sync::mpsc;
use tokio_util::sync::CancellationToken;

use crate::error::AppError;

pub mod gemini;

/// An image attached to a question (base64-encoded, ready for `inlineData`).
#[derive(Debug, Clone)]
pub struct AttachedImage {
    pub mime_type: String,
    pub data_base64: String,
}

/// Anything a provider sends back while answering a single question.
#[derive(Debug, Clone, serde::Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum StreamEvent {
    Started,
    Chunk { text: String },
    Completed { model_version: Option<String> },
    Failed { message: String },
}

#[async_trait]
pub trait AIProvider: Send + Sync {
    /// Stream the answer for `question`, emitting events on `tx`.
    /// Must return promptly when `cancel` fires; no `Failed` event should be
    /// emitted when the caller cancels.
    async fn stream_answer(
        &self,
        question: String,
        image: Option<AttachedImage>,
        tx: mpsc::Sender<StreamEvent>,
        cancel: CancellationToken,
    );
}

/// Shared system prompt: this is an explainer, not a chat partner.
pub const SYSTEM_INSTRUCTION: &str = r#"You are QuickAsk, a concise contextual explanation assistant.

Your job is to explain concepts, sentences, terminology, technical details, and unfamiliar ideas.

Rules:

1. Default to one or two sentences.
2. Use plain, accessible English.
3. Explain technical terminology when necessary.
4. Prefer concrete explanations over abstract definitions.
5. Give an example only when it materially improves understanding.
6. Never provide a lengthy introduction.
7. Never conclude with generic offers to help further.
8. Never initiate a conversation.
9. Never refer to previous questions.
10. Do not assume persistent user context.
11. Preserve important technical nuance.
12. If the question is ambiguous, state the most likely interpretation and briefly identify the ambiguity.
13. If more explanation is genuinely required, use up to four sentences.
14. Do not sacrifice correctness just to be short.

Return only the explanation."#;

/// Map an [AppError] to a `Failed` event with a user-friendly message.
pub fn failed_event(error: AppError) -> StreamEvent {
    if let Some(detail) = error.detail() {
        eprintln!("quickask: {detail}");
    }
    StreamEvent::Failed {
        message: error.to_string(),
    }
}
