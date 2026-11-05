#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
install_dir="${XDG_DATA_HOME:-$HOME/.local/share}/quickask"
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/quickask"
service_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

command -v qs >/dev/null 2>&1 || {
  echo "QuickAsk needs Quickshell (qs), but it was not found on PATH." >&2
  exit 1
}
command -v hyprctl >/dev/null 2>&1 || {
  echo "Warning: hyprctl was not found. Install on an Omarchy/Hyprland session before using the shortcut." >&2
}
command -v cargo >/dev/null 2>&1 || {
  echo "QuickAsk needs cargo to build the Rust backend." >&2
  exit 1
}

echo "Building QuickAsk backend..."
cargo build --manifest-path "$project_dir/backend/Cargo.toml" --release

mkdir -p "$install_dir/shell" "$install_dir/backend" "$config_dir" "$service_dir"
cp -a "$project_dir/shell/." "$install_dir/shell/"
install -m 0755 "$project_dir/backend/target/release/quickask-backend" "$install_dir/backend/quickask-backend"

if [[ ! -e "$config_dir/config.toml" ]]; then
  install -m 0644 "$project_dir/config/config.example.toml" "$config_dir/config.toml"
fi
if [[ ! -e "$config_dir/credentials" ]]; then
  install -m 0600 /dev/null "$config_dir/credentials"
else
  chmod 600 "$config_dir/credentials"
fi
install -m 0644 "$project_dir/systemd/quickask.service" "$service_dir/quickask.service"

if command -v systemctl >/dev/null 2>&1; then
  if systemctl --user daemon-reload \
      && systemctl --user enable --now quickask.service; then
    :
  else
    echo "The user systemd manager is not available in this shell; service was installed but not started."
    echo "Start it after login with: systemctl --user enable --now quickask.service"
  fi
else
  echo "systemctl was not found; start manually with:"
  echo "  qs --no-duplicate -p '$install_dir/shell/shell.qml'"
fi

cat <<EOF

QuickAsk installed to: $install_dir
Config:                 $config_dir/config.toml
Credentials:            $config_dir/credentials (mode 0600)

Set GEMINI_API_KEY in the environment, or add this line to credentials:
  api_key = "YOUR_KEY"

Add the Hyprland binding described in README.md, then reload Hyprland.
EOF
