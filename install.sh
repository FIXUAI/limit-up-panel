#!/usr/bin/env bash
set -euo pipefail

REPO_RAW_BASE="https://raw.githubusercontent.com/FIXUAI/limit-up-panel/main"
INSTALL_BIN="/usr/local/bin/limit-up"
INSTALL_DIR="/etc/limit-up"
CONFIG_PATH="$INSTALL_DIR/upload-limit.conf"
TMP_SCRIPT="$(mktemp)"
TMP_CONFIG="$(mktemp)"

cleanup() {
  rm -f "$TMP_SCRIPT" "$TMP_CONFIG"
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
  apt update
  apt install -y wget
  wget -qO "$out" "$url"
}

ensure_runtime_deps() {
  local need_update=0
  local packages=()

  if ! command -v tc >/dev/null 2>&1 || ! command -v ip >/dev/null 2>&1; then
    packages+=(iproute2)
    need_update=1
  fi

  if ! command -v grep >/dev/null 2>&1; then
    packages+=(grep)
    need_update=1
  fi

  if ! command -v sed >/dev/null 2>&1; then
    packages+=(sed)
    need_update=1
  fi

  if ! command -v systemctl >/dev/null 2>&1; then
    packages+=(systemd)
    need_update=1
  fi

  if [[ ${#packages[@]} -gt 0 ]]; then
    echo "正在安装运行依赖：${packages[*]}"
    if [[ $need_update -eq 1 ]]; then
      apt update
    fi
    apt install -y "${packages[@]}"
  fi
}

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "请使用 root 运行安装脚本。"
  exit 1
fi

ensure_runtime_deps
mkdir -p "$INSTALL_DIR"

fetch_file "$REPO_RAW_BASE/debian12-upload-limit.sh" "$TMP_SCRIPT"
fetch_file "$REPO_RAW_BASE/upload-limit.conf" "$TMP_CONFIG"

install -m 755 "$TMP_SCRIPT" "$INSTALL_BIN"
if [[ ! -f "$CONFIG_PATH" ]]; then
  install -m 644 "$TMP_CONFIG" "$CONFIG_PATH"
fi

echo "安装完成。"
echo "命令：$INSTALL_BIN"
echo "配置：$CONFIG_PATH"
echo "运行：limit-up"
