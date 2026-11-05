#!/usr/bin/env bash
set -euo pipefail

install_dir="${XDG_DATA_HOME:-$HOME/.local/share}/quickask"
service_file="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/quickask.service"

if command -v systemctl >/dev/null 2>&1; then
  systemctl --user disable --now quickask.service >/dev/null 2>&1 || true
  systemctl --user daemon-reload >/dev/null 2>&1 || true
fi

rm -f -- "$service_file"
rm -rf -- "$install_dir"

echo "QuickAsk binaries, QML files, and the user service were removed."
echo "Your config and credentials were preserved at ${XDG_CONFIG_HOME:-$HOME/.config}/quickask."
