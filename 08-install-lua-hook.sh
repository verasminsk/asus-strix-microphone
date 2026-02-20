#!/usr/bin/env bash
# 08-install-lua-hook.sh — Устанавливает WirePlumber Lua hook для фиксации mic volume
#
# Устанавливает:
#   ~/.config/wireplumber/scripts/fix-mic-volume.lua  (Lua hook)
#   ~/.config/wireplumber/wireplumber.conf.d/50-fix-mic-volume.conf  (загрузка скрипта)
#
# Не устанавливает: systemd services, cron, внешние скрипты.
# Всё работает нативно внутри WirePlumber.
set -euo pipefail

SCRIPT_DIR="$HOME/.config/wireplumber/scripts"
CONF_DIR="$HOME/.config/wireplumber/wireplumber.conf.d"
SOURCE_DIR="$(dirname "$0")"

echo "============================================"
echo "  Installing WirePlumber mic volume hook"
echo "============================================"
echo

# 1. Lua script
echo "[1] Installing Lua script"
mkdir -p "$SCRIPT_DIR"
cp "$SOURCE_DIR/fix-mic-volume.lua" "$SCRIPT_DIR/fix-mic-volume.lua"
echo "  ✓ $SCRIPT_DIR/fix-mic-volume.lua"
echo

# 2. WP config fragment
echo "[2] Installing WirePlumber config"
mkdir -p "$CONF_DIR"
cat > "$CONF_DIR/50-fix-mic-volume.conf" << 'EOF'
# Load custom Lua hook to enforce 20% volume on built-in mic.
# The hook fires on every Route param change for alsa_card.pci-0000_06_00.6
# and resets input volume to 0.008 (cubic) = 20% (displayed).
# USB mics and other devices are not affected.
wireplumber.components = [
  {
    name = fix-mic-volume.lua, type = script/lua
    provides = hooks.device.fix-mic-volume
  }
]
EOF
echo "  ✓ $CONF_DIR/50-fix-mic-volume.conf"
echo

# 3. Restart WirePlumber
echo "[3] Restarting WirePlumber"
systemctl --user restart wireplumber.service
sleep 3
echo "  ✓ WirePlumber restarted"
echo

# 4. Verify script loaded
echo "[4] Checking WirePlumber status"
if systemctl --user is-active wireplumber.service &>/dev/null; then
    echo "  ✓ WirePlumber is running"
else
    echo "  ✗ WirePlumber failed to start!"
    echo "  Check: journalctl --user -u wireplumber --no-pager -n 30"
    exit 1
fi

# Check for Lua errors
echo
echo "  Recent WirePlumber logs (check for errors):"
journalctl --user -u wireplumber --no-pager -n 15 2>/dev/null | grep -i "fix-mic\|error\|lua\|fail" || echo "  (no relevant log lines)"
echo

# 5. Quick test
echo "[5] Quick test — setting mic to 20%"
MIC_ID=$(wpctl status 2>/dev/null \
    | sed -n '/Audio/,/Video/p' \
    | sed -n '/Sources:/,/Filters:\|Streams:/p' \
    | grep "Family 17h" \
    | grep -oP '\d+(?=\.)' \
    | head -1 || true)

if [ -n "$MIC_ID" ]; then
    wpctl set-volume "$MIC_ID" 0.20
    echo "  Node $MIC_ID: $(wpctl get-volume "$MIC_ID" 2>/dev/null)"
    echo
    echo "  ★ Now disconnect BT and check:"
    echo "    wpctl get-volume $MIC_ID"
    echo "    (volume should stay ~0.20 or snap back within 1-2 sec)"
else
    echo "  ⚠ Could not find mic node"
    echo "  wpctl status | grep -A5 Sources:"
    wpctl status 2>/dev/null | grep -A5 "Sources:" | head -10
fi
echo

echo "============================================"
echo "  Installation complete"
echo "============================================"
echo
echo "  Logs:     journalctl --user -u wireplumber -f | grep fix-mic"
echo "  Rollback: rm $SCRIPT_DIR/fix-mic-volume.lua"
echo "            rm $CONF_DIR/50-fix-mic-volume.conf"
echo "            systemctl --user restart wireplumber"
echo
