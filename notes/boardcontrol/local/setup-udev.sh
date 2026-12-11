#!/bin/bash
# Install the local QCOM/RB3 udev rules and check group membership.
# Run as your normal user; sudo is used only for the system paths.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
RULE="$HERE/99-qcom-rb3.rules"
DEST=/etc/udev/rules.d/99-qcom-rb3.rules

[ -f "$RULE" ] || { echo "missing $RULE" >&2; exit 1; }

echo "== installing $DEST"
sudo install -m 0644 "$RULE" "$DEST"
sudo udevadm control --reload-rules
sudo udevadm trigger
echo "== udev rules reloaded"

echo "== checking dialout membership"
if id -nG "$USER" | tr ' ' '\n' | grep -qx dialout; then
    echo "   $USER is in dialout"
else
    echo "   adding $USER to dialout (log out/in for it to take effect)"
    sudo usermod -aG dialout "$USER"
fi

echo "== qdl"
if command -v qdl >/dev/null 2>&1; then
    qdl --version
else
    echo "   qdl not in PATH; expected at ~/.local/bin/qdl (symlink to ~/tools/qdl/build/qdl)"
fi

echo "== adb"
command -v adb >/dev/null 2>&1 && adb version | head -1 || echo "   adb missing"

echo
echo "Done. If the board was already plugged in, unplug/replug it"
echo "or run: sudo udevadm trigger --subsystem-match=usb --action=change"
