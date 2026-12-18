//! Configuration loading for quickask.
//!
//! Reads `~/.config/quickask/config.toml` over built-in defaults.
//! Never reads or stores the API key here; see `credentials()` in `main.rs`.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct Settings {
    pub general: General,
    pub ai: Ai,
    pub appearance: Appearance,
    pub capture: CaptureConfig,
    pub shortcuts: Shortcuts,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct General {
    pub theme: String,
    pub width: u32,
    pub top_offset: u32,
    pub animation_enabled: bool,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct Ai {
    pub provider: String,
    pub model: String,
    pub temperature: f32,
    pub max_output_tokens: u32,
    pub timeout_seconds: u64,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct Appearance {
    // Monochrome theme: no accent color and no glass/blur toggle. Unknown
    // legacy keys (`accent_color`, `blur_enabled`) in existing config files
    // are ignored by serde, so old configs keep loading unchanged.
    pub background_opacity: f32,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct CaptureConfig {
    pub hide: bool,
}

impl Default for CaptureConfig {
    fn default() -> Self {
        Self { hide: true }
    }
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct Shortcuts {
    pub toggle: String,
}

impl Default for Shortcuts {
    fn default() -> Self {
        Self {
            toggle: "SUPER+A".into(),
        }
    }
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            general: General::default(),
            ai: Ai::default(),
            appearance: Appearance::default(),
            capture: CaptureConfig::default(),
            shortcuts: Shortcuts::default(),
        }
    }
}

impl Default for General {
    fn default() -> Self {
        General {
            theme: "dark".into(),
            width: 600,
            top_offset: 12,
            animation_enabled: true,
        }
    }
}

impl Default for Ai {
    fn default() -> Self {
        Ai {
            provider: "gemini".into(),
            model: "gemini-3.5-flash-lite".into(),
            temperature: 0.3,
            max_output_tokens: 300,
            timeout_seconds: 20,
        }
    }
}

impl Default for Appearance {
    fn default() -> Self {
        Appearance {
            background_opacity: 1.0,
        }
    }
}

impl Settings {
    pub fn load() -> Settings {
        let path = config_path();
        match std::fs::read_to_string(&path) {
            Ok(text) => match toml::from_str::<Settings>(&text) {
                Ok(s) => s,
                Err(e) => {
                    eprintln!("quickask: invalid config at {path:?}: {e}; using defaults");
                    Settings::default()
                }
            },
            Err(_) => Settings::default(),
        }
    }
}

/// `~/.config/quickask/config.toml`
pub fn config_path() -> std::path::PathBuf {
    dirs::config_dir()
        .unwrap_or_else(|| std::path::PathBuf::from("."))
        .join("quickask")
        .join("config.toml")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_example_config() {
        let s: Settings = toml::from_str(
            r#"
            [general]
            width = 600

            [ai]
            model = "gemini-3.5-flash"
            temperature = 0.5
            max_output_tokens = 500

            [appearance]
            background_opacity = 0.9
            accent_color = '#ffffff'
            blur_enabled = true
            "#,
        )
        .unwrap();
        assert_eq!(s.general.width, 600);
        assert_eq!(s.general.top_offset, 12); // default kept
        assert_eq!(s.ai.model, "gemini-3.5-flash");
        assert_eq!(s.ai.timeout_seconds, 20); // default kept
        // Legacy accent/blur keys above parse but are ignored (monochrome theme).
        assert_eq!(s.appearance.background_opacity, 0.9);
        assert!(s.capture.hide);
    }

    #[test]
    fn empty_text_gives_defaults() {
        let s: Settings = toml::from_str("").unwrap();
        assert_eq!(s.ai.model, "gemini-3.5-flash-lite");
        assert_eq!(s.general.width, 600);
        assert!(s.capture.hide);
    }
}
