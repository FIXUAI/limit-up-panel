#!/usr/bin/env bash
set -euo pipefail

SERVICE_PATH="/etc/systemd/system/debian12-upload-limit.service"
INSTALL_BIN="/usr/local/bin/limit-up"
INSTALL_DIR="/etc/limit-up"

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "请使用 root 运行卸载脚本。"
  exit 1
fi

if [[ -f "$SERVICE_PATH" ]]; then
  systemctl disable debian12-upload-limit.service >/dev/null 2>&1 || true
  rm -f "$SERVICE_PATH"
  systemctl daemon-reload
fi

rm -f "$INSTALL_BIN"
rm -rf "$INSTALL_DIR"

echo "卸载完成。"
