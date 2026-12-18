#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
install_dir="${XDG_DATA_HOME:-$HOME/.local/share}/ora"
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/ora"
legacy_config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/quickask"
service_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

command -v qs >/dev/null 2>&1 || {
  echo "oRa needs Quickshell (qs), but it was not found on PATH." >&2
  exit 1
}
command -v hyprctl >/dev/null 2>&1 || {
  echo "Warning: hyprctl was not found. Install on an Omarchy/Hyprland session before using the shortcut." >&2
}
command -v cargo >/dev/null 2>&1 || {
  echo "oRa needs cargo to build the Rust backend." >&2
  exit 1
}

echo "Building oRa backend..."
cargo build --manifest-path "$project_dir/backend/Cargo.toml" --release

# Migrate a pre-rename (QuickAsk) install, if present: copy config and
# credentials forward and retire the old service so only oRa runs.
if [[ -d "$legacy_config_dir" ]]; then
  mkdir -p "$config_dir"
  for f in config.toml credentials; do
    if [[ -e "$legacy_config_dir/$f" && ! -e "$config_dir/$f" ]]; then
      cp -a "$legacy_config_dir/$f" "$config_dir/$f"
      echo "Migrated $f from $legacy_config_dir (old copy left in place; remove it when ready)."
    fi
  done
fi
if [[ -e "$service_dir/quickask.service" ]]; then
  systemctl --user disable --now quickask.service >/dev/null 2>&1 || true
  rm -f -- "$service_dir/quickask.service"
fi
systemctl --user daemon-reload >/dev/null 2>&1 || true

rm -rf -- "$install_dir"
mkdir -p "$install_dir/shell" "$install_dir/backend" "$config_dir" "$service_dir"
cp -a "$project_dir/shell/." "$install_dir/shell/"
install -m 0755 "$project_dir/backend/target/release/ora-backend" "$install_dir/backend/ora-backend"

if [[ ! -e "$config_dir/config.toml" ]]; then
  install -m 0644 "$project_dir/config/config.example.toml" "$config_dir/config.toml"
fi
if [[ ! -e "$config_dir/credentials" ]]; then
  install -m 0600 /dev/null "$config_dir/credentials"
else
  chmod 600 "$config_dir/credentials"
fi
install -m 0644 "$project_dir/systemd/ora.service" "$service_dir/ora.service"

if command -v systemctl >/dev/null 2>&1; then
  if systemctl --user daemon-reload \
      && systemctl --user enable --now ora.service; then
    :
  else
    echo "The user systemd manager is not available in this shell; service was installed but not started."
    echo "Start it after login with: systemctl --user enable --now ora.service"
  fi
else
  echo "systemctl was not found; start manually with:"
  echo "  qs --no-duplicate -p '$install_dir/shell/shell.qml'"
fi

cat <<EOF

oRa installed to: $install_dir
Config:                 $config_dir/config.toml
Credentials:            $config_dir/credentials (mode 0600)

Set GEMINI_API_KEY in the environment, or add this line to credentials:
  api_key = "YOUR_KEY"

Add the Hyprland binding described in README.md, then reload Hyprland.
EOF
