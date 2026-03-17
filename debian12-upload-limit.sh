#!/usr/bin/env bash
set -euo pipefail

# Debian 12 上传限速面板（持久化增强版，基于 tc tbf）
# 支持：固定菜单、网卡选择、自定义速率、状态查看、配置持久化、systemd 开机恢复

DEFAULT_IFACE="eth0"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$SCRIPT_DIR/upload-limit.conf}"
INSTALL_PATH="/usr/local/bin/debian12-upload-limit"
SERVICE_PATH="/etc/systemd/system/debian12-upload-limit.service"
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

SELECTED_IFACE=""
CURRENT_RATE_MBIT=""

need_root() {
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    echo -e "${RED}[错误]${NC} 请使用 root 运行此脚本。"
    exit 1
  fi
}

need_cmd() {
  local missing=0
  for cmd in tc ip awk grep sed cp chmod systemctl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo -e "${RED}[错误]${NC} 缺少命令：$cmd"
      missing=1
    fi
  done
  if [[ $missing -ne 0 ]]; then
    echo "Debian 12 可安装：apt update && apt install -y iproute2 systemd gawk grep sed coreutils"
    exit 1
  fi
}

ensure_config() {
  if [[ ! -f "$CONFIG_FILE" ]]; then
    mkdir -p "$(dirname "$CONFIG_FILE")"
    cat > "$CONFIG_FILE" <<EOF
# upload-limit.conf
IFACE=""
RATE_MBIT=""
EOF
  fi
}

load_config() {
  ensure_config
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
  SELECTED_IFACE="${IFACE:-}"
  CURRENT_RATE_MBIT="${RATE_MBIT:-}"
}

save_config() {
  mkdir -p "$(dirname "$CONFIG_FILE")"
  cat > "$CONFIG_FILE" <<EOF
# upload-limit.conf
IFACE="${SELECTED_IFACE}"
RATE_MBIT="${CURRENT_RATE_MBIT}"
EOF
}

iface_exists() {
  ip link show "$1" >/dev/null 2>&1
}

list_ifaces() {
  ip -o link show | awk -F': ' '{print $2}' | sed 's/@.*//' | grep -v '^lo$'
}

pick_default_iface() {
  if [[ -n "$SELECTED_IFACE" ]] && iface_exists "$SELECTED_IFACE"; then
    echo "$SELECTED_IFACE"
    return
  fi
  if iface_exists "$DEFAULT_IFACE"; then
    echo "$DEFAULT_IFACE"
    return
  fi
  list_ifaces | head -n1
}

choose_iface_interactive() {
  local ifaces choice idx iface current
  mapfile -t ifaces < <(list_ifaces)

  if [[ ${#ifaces[@]} -eq 0 ]]; then
    echo -e "${RED}[错误]${NC} 未检测到可用网卡。"
    return 1
  fi

  current="${SELECTED_IFACE:-$(pick_default_iface)}"

  while true; do
    clear || true
    echo "请选择要操作的网卡："
    echo
    for idx in "${!ifaces[@]}"; do
      iface="${ifaces[$idx]}"
      if [[ "$iface" == "$current" ]]; then
        echo "$((idx+1))). ${iface}  [当前]"
      else
        echo "$((idx+1))). ${iface}"
      fi
    done
    echo "0). 返回主菜单"
    echo
    read -r -p "请输入对应数字选择网卡：" choice

    if [[ "$choice" == "0" ]]; then
      return 1
    fi

    if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#ifaces[@]} )); then
      SELECTED_IFACE="${ifaces[$((choice-1))]}"
      save_config
      echo -e "${GREEN}[成功]${NC} 已切换到网卡 ${SELECTED_IFACE}"
      sleep 1
      return 0
    fi

    echo -e "${RED}[错误]${NC} 请输入有效数字。"
    sleep 1
  done
}

get_current_limit() {
  local iface="$1"
  local line rate
  line=$(tc qdisc show dev "$iface" 2>/dev/null | grep 'tbf ' || true)
  if [[ -z "$line" ]]; then
    echo "未限制"
    return
  fi
  rate=$(sed -n 's/.*rate \([^ ]*\).*/\1/p' <<<"$line")
  [[ -n "$rate" ]] && echo "$rate" || echo "已限制（无法解析具体速率）"
}

apply_limit() {
  local iface="$1"
  local rate_mbit="$2"

  tc qdisc replace dev "$iface" root tbf \
    rate "${rate_mbit}mbit" \
    burst 256kb \
    latency 50ms

  CURRENT_RATE_MBIT="$rate_mbit"
  save_config
  echo -e "${GREEN}[成功]${NC} 已将网卡${iface}的出站带宽限制为${rate_mbit} Mbps！"
}

clear_limit() {
  local iface="$1"
  if tc qdisc show dev "$iface" 2>/dev/null | grep -q 'tbf '; then
    tc qdisc del dev "$iface" root
    CURRENT_RATE_MBIT=""
    save_config
    echo -e "${GREEN}[成功]${NC} 已解除网卡${iface}的所有限速，恢复满速！"
  else
    CURRENT_RATE_MBIT=""
    save_config
    echo -e "${YELLOW}[提示]${NC} 网卡${iface}当前没有检测到由本脚本设置的限速规则。"
  fi
}

show_status() {
  local iface="$1"
  local status detail
  status=$(get_current_limit "$iface")
  echo -e "${CYAN}当前网卡：${iface}${NC}"
  echo -e "${CYAN}当前限速状态：${status}${NC}"
  if [[ -n "$CURRENT_RATE_MBIT" ]]; then
    echo -e "${CYAN}配置文件中的保存值：${CURRENT_RATE_MBIT} Mbps${NC}"
  else
    echo -e "${CYAN}配置文件中的保存值：未设置${NC}"
  fi
  detail=$(tc qdisc show dev "$iface" 2>/dev/null || true)
  if [[ -n "$detail" ]]; then
    echo "---- tc qdisc ----"
    echo "$detail"
  fi
}

show_all_ifaces() {
  local iface idx=1
  echo "检测到的所有网卡："
  while IFS= read -r iface; do
    if [[ -z "$iface" ]]; then
      continue
    fi
    if [[ "$iface" == "$SELECTED_IFACE" ]]; then
      echo "${idx}. ${iface}  [当前]"
    else
      echo "${idx}. ${iface}"
    fi
    idx=$((idx+1))
  done < <(list_ifaces)
}

custom_limit() {
  local iface="$1"
  local rate
  read -r -p "请输入要设置的上传限速值（单位 Mbps，例如 55）：" rate
  if [[ ! "$rate" =~ ^[1-9][0-9]*$ ]]; then
    echo -e "${RED}[错误]${NC} 请输入正整数 Mbps 值。"
    return 1
  fi
  apply_limit "$iface" "$rate"
}

auto_apply_saved_limit() {
  load_config
  if [[ -z "$SELECTED_IFACE" ]] || ! iface_exists "$SELECTED_IFACE"; then
    SELECTED_IFACE="$(pick_default_iface)"
  fi
  if [[ -n "$CURRENT_RATE_MBIT" ]] && [[ "$CURRENT_RATE_MBIT" =~ ^[1-9][0-9]*$ ]] && iface_exists "$SELECTED_IFACE"; then
    tc qdisc replace dev "$SELECTED_IFACE" root tbf \
      rate "${CURRENT_RATE_MBIT}mbit" \
      burst 256kb \
      latency 50ms
    echo "已自动恢复：网卡 ${SELECTED_IFACE} 上传限速 ${CURRENT_RATE_MBIT} Mbps"
  else
    echo "未发现可自动恢复的限速配置。"
  fi
}

install_service() {
  cp "$0" "$INSTALL_PATH"
  chmod 755 "$INSTALL_PATH"
  cat > "$SERVICE_PATH" <<EOF
[Unit]
Description=Debian12 upload limit auto-restore
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=${INSTALL_PATH} --apply-saved
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable debian12-upload-limit.service >/dev/null
  echo -e "${GREEN}[成功]${NC} 已安装开机自动恢复服务。"
  echo "服务名：debian12-upload-limit.service"
}

remove_service() {
  if [[ -f "$SERVICE_PATH" ]]; then
    systemctl disable debian12-upload-limit.service >/dev/null 2>&1 || true
    rm -f "$SERVICE_PATH"
    systemctl daemon-reload
    echo -e "${GREEN}[成功]${NC} 已移除开机自动恢复服务。"
  else
    echo -e "${YELLOW}[提示]${NC} 未检测到已安装的服务。"
  fi
}

show_service_status() {
  if systemctl is-enabled debian12-upload-limit.service >/dev/null 2>&1; then
    echo -e "${CYAN}开机自启服务：已启用${NC}"
  else
    echo -e "${CYAN}开机自启服务：未启用${NC}"
  fi
  systemctl status debian12-upload-limit.service --no-pager 2>/dev/null | sed -n '1,8p' || true
}

pause_wait() {
  read -r -p "按回车键继续.." _
}

menu() {
  local iface="$1"
  clear || true
  echo "当前生效网卡：${iface}"
  echo "［注意］本脚本配置的限速存在于内存中；增强版可保存配置并开机自动恢复。"
  echo "1.显示所有网卡"
  echo "2.选择网卡"
  echo "3.设置自定义上传限速"
  echo "4.安装开机自动恢复服务"
  echo "5.限制速率为40Mbps"
  echo "6.限制速率为60Mbps"
  echo "7.限制速率为80Mbps"
  echo "8.限制速率为100Mbps"
  echo "9.查看当前限速状态"
  echo "10.解除所有限速（恢复满速）"
  echo "11.移除开机自动恢复服务"
  echo "12.查看开机自启服务状态"
  echo "0.退出面板"
}

main() {
  need_root
  need_cmd

  if [[ "${1:-}" == "--apply-saved" ]]; then
    auto_apply_saved_limit
    exit 0
  fi

  load_config
  SELECTED_IFACE="$(pick_default_iface)"
  if [[ -z "$SELECTED_IFACE" ]] || ! iface_exists "$SELECTED_IFACE"; then
    echo -e "${RED}[错误]${NC} 未找到可用网卡。"
    exit 1
  fi
  save_config

  local choice
  while true; do
    menu "$SELECTED_IFACE"
    read -r -p "请输入对应的数字［0-12］：" choice
    case "$choice" in
      1) show_all_ifaces; pause_wait ;;
      2) choose_iface_interactive || true ;;
      3) custom_limit "$SELECTED_IFACE" || true; pause_wait ;;
      4) install_service; pause_wait ;;
      5) apply_limit "$SELECTED_IFACE" 40; pause_wait ;;
      6) apply_limit "$SELECTED_IFACE" 60; pause_wait ;;
      7) apply_limit "$SELECTED_IFACE" 80; pause_wait ;;
      8) apply_limit "$SELECTED_IFACE" 100; pause_wait ;;
      9) show_status "$SELECTED_IFACE"; pause_wait ;;
      10) clear_limit "$SELECTED_IFACE"; pause_wait ;;
      11) remove_service; pause_wait ;;
      12) show_service_status; pause_wait ;;
      0) echo "已退出。"; exit 0 ;;
      *) echo -e "${RED}[错误]${NC} 请输入 0-12 之间的数字。"; pause_wait ;;
    esac
  done
}

main "$@"
