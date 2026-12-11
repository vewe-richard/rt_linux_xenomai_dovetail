#!/bin/bash
# boardctl-local.sh — local (no relay / no remote server) board control helper
#
# Designed for the laptop when the RB3 Gen2 / customer board is connected
# directly over USB. Complements the older boardctl.sh, which depends on the
# RB3 server and its WiFi relays.
#
# Usage: ./boardctl-local.sh <command> [args]
#   status                 show USB / serial / ADB / qdl state
#   wait <normal|edl> [t]  wait until the board enumerates (default 60s)
#   usb-reset              toggle authorized for 05c6 devices (fix stuck USB)
#   serial [dev]           open the board console (picocom/minicom)
#   boot-log [secs] [dev]  capture the console to a file
#   qdl-flash <dir> [--dry-run]
#                          flash a QLI/qcomflash directory via qdl
#   enter-qdl              print the manual EDL entry procedure
#   adb [args...]          run adb (default: devices)
#
# Environment:
#   QDL_BIN      qdl binary (default: qdl from PATH, else ~/.local/bin/qdl)
#   ADB_SERIAL   expected ADB serial (informational, default 5e90b593)
#   SERIAL_DEV   force a serial device instead of auto-detecting

set -uo pipefail

QDL_BIN="${QDL_BIN:-$(command -v qdl 2>/dev/null || echo "$HOME/.local/bin/qdl")}"
ADB_SERIAL="${ADB_SERIAL:-5e90b593}"
SERIAL_DEV="${SERIAL_DEV:-}"

VID_QCOM="05c6"
PID_NORMAL="9135"
PID_EDL="9008"
VID_SERIAL="067b"
PID_SERIAL="23a3"

die()  { echo "ERROR: $*" >&2; exit 1; }
info() { echo "[info] $*"; }

usage() { sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; }

find_usb() {  # find_usb <pid> -> sysfs device paths
	local pid="$1" d
	for d in /sys/bus/usb/devices/*; do
		[ -f "$d/idVendor" ] || continue
		[ "$(cat "$d/idVendor" 2>/dev/null)" = "$VID_QCOM" ] || continue
		[ "$(cat "$d/idProduct" 2>/dev/null)" = "$pid" ] || continue
		echo "$d"
	done
}

usb_present() { [ -n "$(find_usb "$1")" ]; }

serial_candidates() {
	local d props vid pid
	for d in /dev/ttyACM* /dev/ttyUSB*; do
		[ -e "$d" ] || continue
		vid=""; pid=""
		if command -v udevadm >/dev/null 2>&1; then
			props=$(udevadm info -q property -n "$d" 2>/dev/null || true)
			vid=$(printf '%s\n' "$props" | sed -n 's/^ID_VENDOR_ID=//p' | head -1)
			pid=$(printf '%s\n' "$props" | sed -n 's/^ID_MODEL_ID=//p' | head -1)
		fi
		echo "$d ${vid:-?} ${pid:-?}"
	done
}

pick_serial() {
	if [ -n "$SERIAL_DEV" ]; then
		echo "$SERIAL_DEV"
		return 0
	fi
	local line dev vid pid
	# Prefer the PL2303 adapter, then any ACM/USB serial device.
	while read -r dev vid pid; do
		[ -n "$dev" ] || continue
		if [ "$vid" = "$VID_SERIAL" ] && [ "$pid" = "$PID_SERIAL" ]; then
			echo "$dev"; return 0
		fi
	done < <(serial_candidates)
	while read -r dev vid pid; do
		[ -n "$dev" ] || continue
		echo "$dev"; return 0
	done < <(serial_candidates)
	return 1
}

cmd_status() {
	echo "== host"
	echo "   $(whoami)@$(hostname)  kernel $(uname -r)"

	echo "== board USB"
	if usb_present "$PID_NORMAL"; then
		echo "   normal (05c6:$PID_NORMAL): present"
		lsusb -d "$VID_QCOM:$PID_NORMAL" 2>/dev/null | sed 's/^/   /'
	elif usb_present "$PID_EDL"; then
		echo "   EDL/QDL (05c6:$PID_EDL): present"
		lsusb -d "$VID_QCOM:$PID_EDL" 2>/dev/null | sed 's/^/   /'
	else
		echo "   not found (expect 05c6:$PID_NORMAL or 05c6:$PID_EDL)"
	fi

	echo "== serial"
	local found=0
	while read -r dev vid pid; do
		[ -n "$dev" ] || continue
		found=1
		printf '   %s  (usb %s:%s)\n' "$dev" "$vid" "$pid"
	done < <(serial_candidates)
	[ "$found" = 1 ] || echo "   no /dev/ttyACM* or /dev/ttyUSB* found"

	echo "== adb"
	if command -v adb >/dev/null 2>&1; then
		timeout 10 adb devices 2>/dev/null | sed 's/^/   /' || echo "   adb timeout"
		echo "   expected serial: $ADB_SERIAL"
	else
		echo "   adb not installed"
	fi

	echo "== qdl"
	if [ -x "$QDL_BIN" ]; then
		echo "   $QDL_BIN"
		"$QDL_BIN" --version 2>/dev/null | sed 's/^/   /'
	else
		echo "   missing (expected ~/.local/bin/qdl)"
	fi
}

cmd_wait() {
	local mode="${1:-normal}" timeout="${2:-60}" pid deadline
	case "$mode" in
		normal) pid=$PID_NORMAL ;;
		edl)    pid=$PID_EDL ;;
		*) die "usage: wait <normal|edl> [seconds]" ;;
	esac
	deadline=$((SECONDS + timeout))
	while [ "$SECONDS" -lt "$deadline" ]; do
		if usb_present "$pid"; then
			info "found 05c6:$pid"
			return 0
		fi
		sleep 1
	done
	die "timeout waiting for 05c6:$pid"
}

cmd_usb_reset() {
	local d path count=0
	for d in $(find_usb "$PID_NORMAL") $(find_usb "$PID_EDL"); do
		count=$((count + 1))
		if [ -w "$d/authorized" ]; then
			echo 0 > "$d/authorized" || die "cannot write $d/authorized"
			sleep 2
			echo 1 > "$d/authorized" || die "cannot write $d/authorized"
			info "reset $d"
		else
			info "no write permission on $d/authorized; run:"
			echo "   echo 0 | sudo tee $d/authorized; sleep 2; echo 1 | sudo tee $d/authorized"
		fi
	done
	[ "$count" -gt 0 ] || info "no 05c6 device to reset"
}

cmd_serial() {
	local dev="${1:-}"
	[ -n "$dev" ] || dev=$(pick_serial) || die "no serial device found (set SERIAL_DEV=...)"
	[ -e "$dev" ] || die "no such device: $dev"
	if command -v picocom >/dev/null 2>&1; then
		exec picocom -b 115200 "$dev"
	elif command -v minicom >/dev/null 2>&1; then
		exec minicom -D "$dev" -b 115200
	else
		die "install picocom or minicom"
	fi
}

cmd_boot_log() {
	local secs="${1:-60}" dev="${2:-}"
	[ -n "$dev" ] || dev=$(pick_serial) || die "no serial device found (set SERIAL_DEV=...)"
	[ -e "$dev" ] || die "no such device: $dev"
	local out="boot-$(date +%Y%m%d-%H%M%S).log"
	stty -F "$dev" 115200 raw -echo || die "stty failed on $dev (dialout?)"
	info "capturing $dev for ${secs}s -> $out"
	timeout "$secs" cat "$dev" | tee "$out"
	info "saved $out"
}

cmd_qdl_flash() {
	local dir="${1:-}" dry=""
	[ -n "$dir" ] || die "usage: qdl-flash <qcomflash-dir> [--dry-run]"
	[ "${2:-}" = "--dry-run" ] && dry="-n"
	dir=$(cd "$dir" 2>/dev/null && pwd) || die "no such directory: $dir"
	[ -f "$dir/contents.xml" ] || die "$dir/contents.xml not found"
	[ -x "$QDL_BIN" ] || die "qdl not found: $QDL_BIN"

	if [ -z "$dry" ] && ! usb_present "$PID_EDL"; then
		die "board is not in EDL mode (05c6:$PID_EDL); run enter-qdl"
	fi
	info "qdl flash $dir/contents.xml ${dry:-}"
	"$QDL_BIN" $dry flash "$dir/contents.xml"
	if [ -z "$dry" ]; then
		info "flash command finished; board should reset. Run: $0 wait normal"
	fi
}

cmd_enter_qdl() {
	cat <<'EOF'
Enter EDL (05c6:9008) without relays:

  A) Try software first (works only if the bootloader supports it):
       adb shell reboot edl
     or, on some builds:
       adb reboot edl

  B) Manual force-download (always works):
       1. Power the board off (unplug USB-C power / power switch).
       2. Hold the F_DL (force-download) button.
       3. Apply power while still holding F_DL.
       4. Keep holding ~2 s, then release.
       5. Verify:   lsusb | grep 05c6:9008
                    ./boardctl-local.sh wait edl

  Notes:
  - In EDL the serial console is silent; QDL talks over USB (VID 05c6).
  - A fresh EDL entry is needed before each qdl invocation; firehose resets
    the board when done.
EOF
}

cmd_adb() {
	command -v adb >/dev/null 2>&1 || die "adb not installed"
	if [ "$#" -eq 0 ]; then
		timeout 15 adb devices
	else
		adb "$@"
	fi
}

case "${1:-help}" in
	status)      cmd_status ;;
	wait)        shift; cmd_wait "$@" ;;
	usb-reset)   cmd_usb_reset ;;
	serial)      shift; cmd_serial "$@" ;;
	boot-log)    shift; cmd_boot_log "$@" ;;
	qdl-flash)   shift; cmd_qdl_flash "$@" ;;
	enter-qdl)   cmd_enter_qdl ;;
	adb)         shift; cmd_adb "$@" ;;
	help|-h|--help) usage ;;
	*) die "unknown command '$1' (use: $0 help)" ;;
esac
