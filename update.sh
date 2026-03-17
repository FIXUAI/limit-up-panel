#!/usr/bin/env bash
set -euo pipefail

REPO_RAW_BASE="https://raw.githubusercontent.com/FIXUAI/limit-up-panel/main"
INSTALL_BIN="/usr/local/bin/limit-up"
TMP_SCRIPT="$(mktemp)"

cleanup() {
  rm -f "$TMP_SCRIPT"
}
trap cleanup EXIT

fetch_file() {
  local url="$1"
  local out="$2"

  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$url" -o "$out"
    return
  fi

  if command -v wget >/dev/null 2>&1; then
    wget -qO "$out" "$url"
    return
  fi

  echo "未检测到 curl 或 wget，正在尝试安装 wget..."
  apt update && apt install -y wget
  wget -qO "$out" "$url"
}

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "请使用 root 运行更新脚本。"
  exit 1
fi

fetch_file "$REPO_RAW_BASE/debian12-upload-limit.sh" "$TMP_SCRIPT"
install -m 755 "$TMP_SCRIPT" "$INSTALL_BIN"

echo "更新完成。"
echo "当前命令：$INSTALL_BIN"
