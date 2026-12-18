//! JSONL protocol between QML and this process, on stdin/stdout.
//!
//! QML → Rust:
//!   {"type":"ask","request_id":"r1","question":"..."}
//!   {"type":"cancel","request_id":"r1"}
//!   {"type":"attach_image"}   (backend reads the Wayland clipboard image)
//!   {"type":"detach_image"}
//!
//! Rust → QML (one JSON object per line on stdout):
//!   {"type":"started","request_id":"r1"}
//!   {"type":"chunk","request_id":"r1","text":"..."}
//!   {"type":"completed","request_id":"r1","model_version":"..."}
//!   {"type":"error","request_id":"r1","message":"..."}
//!   {"type":"image_attached","mime_type":"image/png","size_bytes":1234}
//!   {"type":"image_detached"}
//!   {"type":"image_error","message":"...","no_image":true}

use serde::Deserialize;

/// One command from QML. Unknown or malformed lines are skipped silently
/// (with a stderr note) — the IPC channel must never wedge the backend.
#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum IpcCommand {
    Ask {
        request_id: String,
        question: String,
    },
    SetCaptureHidden { value: bool },
    Cancel {
        request_id: String,
    },
    /// Read the clipboard image (via wl-paste) and attach it to the next ask.
    AttachImage,
    /// Drop any attached image.
    DetachImage,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_ask() {
        let c: IpcCommand =
            serde_json::from_str(r#"{"type":"ask","request_id":"r1","question":"why?"}"#).unwrap();
        match c {
            IpcCommand::Ask {
                request_id,
                question,
            } => {
                assert_eq!(request_id, "r1");
                assert_eq!(question, "why?");
            }
            _ => panic!("wrong variant"),
        }
    }

    #[test]
    fn parses_cancel() {
        let c: IpcCommand = serde_json::from_str(r#"{"type":"cancel","request_id":"r2"}"#).unwrap();
        match c {
            IpcCommand::Cancel { request_id } => assert_eq!(request_id, "r2"),
            _ => panic!("wrong variant"),
        }
    }

    #[test]
    fn parses_capture_toggle() {
        let c: IpcCommand = serde_json::from_str(
            r#"{"type":"set_capture_hidden","value":false}"#,
        ).unwrap();
        match c {
            IpcCommand::SetCaptureHidden { value } => assert!(!value),
            _ => panic!("wrong variant"),
        }
    }

    #[test]
    fn parses_attach_and_detach_image() {
        let a: IpcCommand = serde_json::from_str(r#"{"type":"attach_image"}"#).unwrap();
        assert!(matches!(a, IpcCommand::AttachImage));
        let d: IpcCommand = serde_json::from_str(r#"{"type":"detach_image"}"#).unwrap();
        assert!(matches!(d, IpcCommand::DetachImage));
    }

    #[test]
    fn malformed_fails_to_parse() {
        let r = serde_json::from_str::<IpcCommand>(r#"{"type":"ask"}"#);
        assert!(r.is_err());
        let r = serde_json::from_str::<IpcCommand>("not json at all");
        assert!(r.is_err());
    }

    #[test]
    fn unknown_type_is_rejected_not_panic() {
        let r = serde_json::from_str::<IpcCommand>(r#"{"type":"explode"}"#);
        assert!(r.is_err());
    }
}
