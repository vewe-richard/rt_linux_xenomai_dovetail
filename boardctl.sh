#!/bin/bash
# boardctl.sh — RB3 Gen2 Vision Kit 交互控制脚本
# 运行于 RB3 server (rb3dev)，管理板子电源、ADB、串口
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'
BOLD='\033[1m'; NC='\033[0m'

# ── 配置 ──────────────────────────────────────────
POWER_RELAY="http://10.0.198.19/relay/1"
FDL_RELAY="http://10.0.198.20/relay/0"
USBHUB_RELAY="http://10.0.198.21/relay/0"
BOARD_USB_ID="05c6:9135"
BOARD_ADB_SERIAL="5e90b593"
SERIAL_ADAPTER_ID="067b:23a3"      # Prolific PL2303GD USB Serial
TTY_DEV="/dev/ttyACM0"
TTY_BAUD="115200"
SUDO_CMD="sudo"

# ── 辅助函数 ──────────────────────────────────────
die()  { echo -e "${RED}[FATAL]${NC} $*"; exit 1; }
warn() { echo -e "${YELLOW}[WARN]${NC}  $*"; }
ok()   { echo -e "${GREEN}[OK]${NC}    $*"; }
info() { echo -e "${BLUE}[INFO]${NC}  $*"; }

relay_state() {
    local url="$1" label="$2"
    local resp
    resp=$(curl -s --connect-timeout 3 --max-time 5 "$url" 2>/dev/null) || {
        echo -e "  ${label}: ${RED}UNREACHABLE${NC}"
        return 0   # don't abort on connection failure
    }
    # Shellies use "ison" (bool), some relays use "state" (string) — try both
    local state
    if echo "$resp" | grep -qP '"ison"\s*:\s*true'; then
        state="on"
    elif echo "$resp" | grep -qP '"ison"\s*:\s*false'; then
        state="off"
    else
        state=$(echo "$resp" | grep -oP '(?<="state":")[^"]*' 2>/dev/null) || state="?"
    fi
    case "$state" in
        on)  echo -e "  ${label}: ${GREEN}ON${NC}"  ; return 0 ;;
        off) echo -e "  ${label}: ${YELLOW}OFF${NC}" ; return 0 ;;
        *)   echo -e "  ${label}: ${RED}? ($resp)${NC}" ; return 0 ;;
    esac
}

relay_set() {
    local url="$1" label="$2" action="$3"
    echo -ne "  ${label} → ${action} ... "
    local resp
    resp=$(curl -s --connect-timeout 3 --max-time 5 "${url}?turn=${action}" 2>/dev/null) || {
        echo -e "${RED}FAIL (unreachable)${NC}"
        return 1
    }
    echo -e "${GREEN}OK${NC} ($resp)"
}

# ── status ────────────────────────────────────────
cmd_status() {
    echo -e "${BOLD}══════════════════════════════════════════════${NC}"
    echo -e "${BOLD}  RB3 Gen2 Vision Kit — 环境状态${NC}"
    echo -e "${BOLD}══════════════════════════════════════════════${NC}"

    # 运行环境
    echo -e "\n${BOLD}[Host]${NC}"
    echo -e "  user@host: $(whoami)@$(hostname)"
    echo -e "  kernel:   $(uname -r)"

    # 继电器状态
    echo -e "\n${BOLD}[Relays]${NC}"
    relay_state "$POWER_RELAY"   "Power (板子电源)"
    relay_state "$FDL_RELAY"     "F_DL  (强制下载)"
    relay_state "$USBHUB_RELAY"  "USB Hub         "

    # USB 设备
    echo -e "\n${BOLD}[USB]${NC}"
    if lsusb 2>/dev/null | grep -q "$BOARD_USB_ID"; then
        ok "Board detected: $BOARD_USB_ID"
    else
        warn "Board USB ($BOARD_USB_ID) not found"
        echo "  (可能: 板子未开机 / USB Hub 断电 / QDL 模式 / Kernel Panic)"
        echo "  提示: 用 '$0 serial-boot' 查看串口 boot log 排查"
    fi
    # 也检查 QDL 模式
    if lsusb 2>/dev/null | grep -q "05c6:9008"; then
        warn "Board in QDL/EDL mode (05c6:9008)"
    fi
    if lsusb 2>/dev/null | grep -q "05c6:900e"; then
        warn "Board in QDLOAD/Firehose mode (05c6:900e)"
    fi

    # ADB
    echo -e "\n${BOLD}[ADB]${NC}"
    if command -v adb &>/dev/null; then
        local adb_out
        adb_out=$(adb devices 2>/dev/null | tail -n +2)
        if echo "$adb_out" | grep -q "$BOARD_ADB_SERIAL"; then
            local adb_status
            adb_status=$(echo "$adb_out" | grep "$BOARD_ADB_SERIAL" | awk '{print $2}')
            case "$adb_status" in
                device)    ok "ADB: $BOARD_ADB_SERIAL — device" ;;
                offline)   warn "ADB: $BOARD_ADB_SERIAL — offline" ;;
                unauthorized) warn "ADB: $BOARD_ADB_SERIAL — unauthorized" ;;
                *)         warn "ADB: $BOARD_ADB_SERIAL — $adb_status" ;;
            esac
        elif echo "$adb_out" | grep -q "device"; then
            warn "ADB: different device connected:"
            echo "$adb_out" | grep -v '^$' | sed 's/^/  /'
        else
            warn "ADB: no device"
        fi
    else
        warn "adb not installed"
    fi

    # 串口
    echo -e "\n${BOLD}[Serial Console]${NC}"
    local has_serial=0
    if lsusb 2>/dev/null | grep -q "$SERIAL_ADAPTER_ID"; then
        ok "Serial adapter: Prolific PL2303GD ($SERIAL_ADAPTER_ID)"
        has_serial=1
    fi
    if [ -e "$TTY_DEV" ]; then
        ok "Serial: $TTY_DEV present (baud: $TTY_BAUD)"
        has_serial=1
    elif [ $has_serial -eq 0 ]; then
        warn "Serial: $TTY_DEV not found, adapter not detected"
        echo "  (UART 线未连接或 USB Hub 未上电)"
    else
        warn "Serial: $TTY_DEV not found (adapter detected but device not created)"
    fi

    echo ""
}

# ── power ─────────────────────────────────────────
cmd_power() {
    local action="${1:-status}"
    case "$action" in
        on)
            echo -e "${BOLD}Power ON${NC}"
            relay_set "$POWER_RELAY" "Power" "on"
            info "等待板子启动中 (expect USB $BOARD_USB_ID in ~30s)..."
            ;;
        off)
            echo -e "${YELLOW}⚠  板子断电确认${NC}"
            read -r -p "  确定要切断板子电源？[y/N] " yn
            [[ "$yn" =~ ^[Yy]$ ]] || { info "取消"; return; }
            relay_set "$POWER_RELAY" "Power" "off"
            ;;
        cycle)
            echo -e "${BOLD}Power CYCLE (reboot)${NC}"
            relay_set "$POWER_RELAY" "Power" "off"
            sleep 3
            relay_set "$POWER_RELAY" "Power" "on"
            info "板子正在重启..."
            ;;
        status)
            relay_state "$POWER_RELAY" "Power (板子电源)"
            ;;
        *) die "用法: $0 power {on|off|cycle|status}" ;;
    esac
}

# ── fdl ───────────────────────────────────────────
cmd_fdl() {
    local action="${1:-status}"
    case "$action" in
        on)
            echo -e "${YELLOW}F_DL 按钮按下（进入 QDL 模式）${NC}"
            relay_set "$FDL_RELAY" "F_DL" "on"
            info "F_DL=ON。提示：需同时断电→上电才会进入 QDL"
            ;;
        off)
            relay_set "$FDL_RELAY" "F_DL" "off"
            ;;
        status)
            relay_state "$FDL_RELAY" "F_DL (强制下载)"
            ;;
        *) die "用法: $0 fdl {on|off|status}" ;;
    esac
}

# ── usb ───────────────────────────────────────────
cmd_usb() {
    local action="${1:-status}"
    case "$action" in
        on)
            relay_set "$USBHUB_RELAY" "USB Hub" "on"
            ;;
        off)
            relay_set "$USBHUB_RELAY" "USB Hub" "off"
            ;;
        reset)
            echo -e "${BOLD}USB Hub 重置（恢复卡住的 USB 设备）${NC}"
            relay_set "$USBHUB_RELAY" "USB Hub" "off"
            sleep 2
            relay_set "$USBHUB_RELAY" "USB Hub" "on"
            info "USB Hub 已重置"
            ;;
        status)
            relay_state "$USBHUB_RELAY" "USB Hub"
            ;;
        *) die "用法: $0 usb {on|off|reset|status}" ;;
    esac
}

# ── adb ───────────────────────────────────────────
cmd_adb() {
    command -v adb &>/dev/null || die "adb 未安装"
    local sub="${1:-shell}"
    case "$sub" in
        shell)
            info "进入 ADB shell (Ctrl+D 退出)..."
            adb shell
            ;;
        reboot)
            info "通过 ADB 重启板子..."
            adb reboot
            ;;
        reboot-bootloader)
            info "通过 ADB 进入 fastboot..."
            adb reboot bootloader
            ;;
        info)
            echo -e "${BOLD}[板子信息]${NC}"
            adb shell "echo '内核:'; uname -a; echo; echo '型号:'; cat /proc/device-tree/model 2>/dev/null || echo N/A; echo; echo '版本:'; cat /proc/version" 2>/dev/null
            ;;
        recover)
            info "重置 USB 授权并重启 ADB server..."
            echo 0 | sudo tee /sys/bus/usb/devices/5-1/authorized 2>/dev/null || warn "无法写入 /sys/bus/usb/devices/5-1/authorized"
            sleep 2
            echo 1 | sudo tee /sys/bus/usb/devices/5-1/authorized 2>/dev/null || warn "无法恢复 USB 授权"
            adb kill-server 2>/dev/null
            sudo adb start-server 2>/dev/null
            sleep 1
            adb devices
            ;;
        *) die "用法: $0 adb {shell|reboot|reboot-bootloader|info|recover}" ;;
    esac
}

# ── console ───────────────────────────────────────
cmd_console() {
    if [ ! -e "$TTY_DEV" ]; then
        die "$TTY_DEV 不存在 —— UART 线未连接或驱动未加载"
    fi
    echo -e "${BOLD}串口 Console: $TTY_DEV @ $TTY_BAUD baud${NC}"
    echo -e "  (按 ${YELLOW}Ctrl+C${NC} 退出)"
    echo ""
    $SUDO_CMD stty -F "$TTY_DEV" "$TTY_BAUD" 2>/dev/null
    $SUDO_CMD cat "$TTY_DEV" | tr "\r" "\n"
}

# ── serial-boot ───────────────────────────────────
cmd_serial_boot() {
    echo -e "${BOLD}Serial Boot Capture${NC} — power cycle + 即时抓取串口"
    echo ""
    info "板子断电..."
    curl -s "http://10.0.198.19/relay/1?turn=off" >/dev/null
    sleep 3

    info "板子上电，开始抓取串口输出 (${YELLOW}Ctrl+C${NC} 退出)..."
    echo ""
    curl -s "http://10.0.198.19/relay/1?turn=on" >/dev/null

    $SUDO_CMD stty -F "$TTY_DEV" "$TTY_BAUD" 2>/dev/null
    $SUDO_CMD cat "$TTY_DEV" | tr "\r" "\n"
}

# ── verify ────────────────────────────────────────
cmd_verify() {
    echo -e "${BOLD}══════════════════════════════════════════════${NC}"
    echo -e "${BOLD}  完整环境验证${NC}"
    echo -e "${BOLD}══════════════════════════════════════════════${NC}"
    local errors=0

    check() {
        local desc="$1"; shift
        echo -ne "  $desc ... "
        if "$@" &>/dev/null; then
            echo -e "${GREEN}PASS${NC}"
        else
            echo -e "${RED}FAIL${NC}"
            ((errors++)) || true
        fi
    }

    echo -e "\n${BOLD}[Basic]${NC}"
    check "whoami=rb3"        [ "$(whoami)" = "rb3" ]
    check "hostname=rb3dev"   [ "$(hostname)" = "rb3dev" ]

    echo -e "\n${BOLD}[Relay connectivity]${NC}"
    check "Power relay"       curl -s --connect-timeout 3 "$POWER_RELAY"
    check "F_DL relay"        curl -s --connect-timeout 3 "$FDL_RELAY"
    check "USB Hub relay"     curl -s --connect-timeout 3 "$USBHUB_RELAY"

    echo -e "\n${BOLD}[Tools]${NC}"
    check "adb"               command -v adb
    check "fastboot"          command -v fastboot

    echo -e "\n${BOLD}[Board]${NC}"
    local relay_on
    relay_on=$(curl -s --connect-timeout 3 "$POWER_RELAY" 2>/dev/null)
    if echo "$relay_on" | grep -qP '"ison"\s*:\s*true'; then relay_on="on"
    elif echo "$relay_on" | grep -qP '"ison"\s*:\s*false'; then relay_on="off"
    else relay_on="?"; fi
    if [ "$relay_on" = "on" ]; then
        check "Board USB ($BOARD_USB_ID)" lsusb 2>/dev/null | grep -q "$BOARD_USB_ID"
        check "ADB device"    adb devices 2>/dev/null | grep -q "$BOARD_ADB_SERIAL.*device"
    else
        warn "Power relay OFF — skipping board checks"
    fi

    echo ""
    if [ $errors -eq 0 ]; then
        ok "所有检查通过 (all checks passed)"
    else
        warn "$errors checks failed"
    fi
}

# ── enter-qdl ─────────────────────────────────────
cmd_enter_qdl() {
    echo -e "${YELLOW}══════════════════════════════════════════════${NC}"
    echo -e "${YELLOW}  进入 QDL (9008) 模式${NC}"
    echo -e "${YELLOW}══════════════════════════════════════════════${NC}"
    echo ""
    echo "步骤:"
    echo "  1) 按下 F_DL 按钮"
    echo "  2) 板子断电"
    echo "  3) 等待 3 秒"
    echo "  4) 板子上电"
    echo "  5) 等待板子进入 QDL"
    echo "  6) 松开 F_DL"
    echo ""
    read -r -p "确定执行？[y/N] " yn
    [[ "$yn" =~ ^[Yy]$ ]] || { info "取消"; return; }

    relay_set "$FDL_RELAY"    "F_DL"   "on"
    sleep 1
    relay_set "$POWER_RELAY"  "Power"  "off"
    sleep 3
    relay_set "$POWER_RELAY"  "Power"  "on"
    info "等待板子进入 QDL 模式 (~10s)..."
    sleep 10
    relay_set "$FDL_RELAY"    "F_DL"   "off"

    if lsusb 2>/dev/null | grep -q "05c6:9008"; then
        ok "QDL 模式: 05c6:9008 (Sahara) 已检测到"
    else
        warn "未检测到 05c6:9008 — 可能还在启动中或失败了"
        echo "  当前 USB 设备:"
        lsusb | grep -i "05c6" || echo "  (none)"
    fi
}

# ── 内核替换 ──────────────────────────────────────
cmd_push_kernel() {
    local image="${1:-}"
    local modules_tgz="${2:-}"

    if [ -z "$image" ]; then
        echo "用法: $0 push-kernel <Image路径> [modules.tgz路径]"
        echo ""
        echo "替换板子 ESP 分区中的 UKI 内核镜像"
        echo "  Image → /EFI/Linux/uki.efi (ESP sda7)"
        echo ""
        echo "示例:"
        echo "  $0 push-kernel ./qcom/arch/arm64/boot/Image"
        echo "  $0 push-kernel ./Image ./kernel-modules.tgz"
        return 1
    fi

    [ -f "$image" ] || die "Image 文件不存在: $image"

    echo -e "${BOLD}内核推送到板子${NC}"
    info "Image: $image ($(du -h "$image" | cut -f1))"

    # 进入 recovery (remount ESP rw)
    adb root 2>/dev/null || warn "adb root 失败（可能已是 root）"
    sleep 1

    adb shell "mount /dev/sda7 /mnt" 2>/dev/null || warn "mount sda7 失败（可能已挂载）"
    adb push "$image" /mnt/EFI/Linux/uki.efi
    ok "内核已推送 → /EFI/Linux/uki.efi"

    if [ -n "$modules_tgz" ] && [ -f "$modules_tgz" ]; then
        info "推送内核模块: $modules_tgz"
        adb push "$modules_tgz" /var/volatile/
        adb shell "tar xzf /var/volatile/$(basename "$modules_tgz") -C /lib/modules/"
        ok "内核模块已解压到 /lib/modules/"
    fi

    adb shell "umount /mnt" 2>/dev/null || true
    echo ""
    ok "完成。板子需重启以加载新内核。"
}

# ── 使用说明 ──────────────────────────────────────
cmd_help() {
    echo "boardctl.sh — RB3 Gen2 Vision Kit 交互控制"
    echo ""
    echo "用法: $0 <command> [args]"
    echo ""
    echo -e "${BOLD}═══ 状态 ═══════════════════════════════════${NC}"
    echo "  status            查看全部状态（继电器、USB、ADB、串口）"
    echo "  verify            完整环境验证（自动化检查）"
    echo ""
    echo -e "${BOLD}═══ 电源控制 ═══════════════════════════════${NC}"
    echo "  power on          板子上电"
    echo "  power off         板子断电（需确认）"
    echo "  power cycle       断电→上电重启"
    echo "  power status      查询电源状态"
    echo ""
    echo -e "${BOLD}═══ 模式控制 ═══════════════════════════════${NC}"
    echo "  fdl on/off        按下/松开 F_DL 按钮"
    echo "  enter-qdl         自动进入 QDL (9008) 模式"
    echo ""
    echo -e "${BOLD}═══ USB ════════════════════════════════════${NC}"
    echo "  usb on/off        USB Hub 上电/断电"
    echo "  usb reset         USB Hub 重置（恢复卡住的设备）"
    echo ""
    echo -e "${BOLD}═══ ADB ════════════════════════════════════${NC}"
    echo "  adb shell          进入 ADB shell"
    echo "  adb info           查看板子信息（内核版本、型号）"
    echo "  adb reboot         重启板子"
    echo "  adb reboot-bootloader  进入 fastboot"
    echo "  adb recover        重置 USB + 重启 ADB server"
    echo ""
    echo -e "${BOLD}═══ 串口 ═══════════════════════════════════${NC}"
    echo "  console           打开串口 console ($TTY_DEV @ $TTY_BAUD)"
    echo "  serial-boot       Power cycle + 即时抓取串口 boot log"
    echo ""
    echo -e "${BOLD}═══ 部署 ═══════════════════════════════════${NC}"
    echo "  push-kernel <Image> [modules.tgz]  推送内核到板子 ESP"
    echo ""
}

# ── 主入口 ────────────────────────────────────────
main() {
    local cmd="${1:-help}"
    case "$cmd" in
        status)       cmd_status ;;
        verify)       cmd_verify ;;
        power)        cmd_power "${2:-}" ;;
        fdl)          cmd_fdl "${2:-}" ;;
        usb)          cmd_usb "${2:-}" ;;
        adb)          cmd_adb "${2:-}" ;;
        console)      cmd_console ;;
        serial-boot)  cmd_serial_boot ;;
        enter-qdl)    cmd_enter_qdl ;;
        push-kernel)  cmd_push_kernel "${2:-}" "${3:-}" ;;
        help|--help|-h) cmd_help ;;
        *)
            echo -e "${RED}未知命令: $cmd${NC}"
            echo "运行 '$0 help' 查看用法"
            exit 1
            ;;
    esac
}

main "$@"
