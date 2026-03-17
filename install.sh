#!/usr/bin/env bash
set -euo pipefail

SRC_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
SCRIPT_SRC="$SRC_DIR/debian12-upload-limit.sh"
CONFIG_SRC="$SRC_DIR/upload-limit.conf"
INSTALL_BIN="/usr/local/bin/limit-up"
INSTALL_DIR="/etc/limit-up"
INSTALL_CFG="$INSTALL_DIR/upload-limit.conf"

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "请使用 root 运行安装脚本。"
  exit 1
fi

mkdir -p "$INSTALL_DIR"
install -m 755 "$SCRIPT_SRC" "$INSTALL_BIN"
if [[ ! -f "$INSTALL_CFG" ]]; then
  install -m 644 "$CONFIG_SRC" "$INSTALL_CFG"
fi

echo "安装完成。"
echo "命令：$INSTALL_BIN"
echo "配置：$INSTALL_CFG"
echo "运行：limit-up"
