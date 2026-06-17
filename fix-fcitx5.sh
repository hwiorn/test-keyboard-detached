#!/bin/bash
#
# fix-fcitx5.sh - robust version
# Ensures fcitx5 is running properly for Korean input layout switching (SHIFT+SPACE etc.)
# when physical keyboard attached. Bypasses the broken fcitx5-wayland-launcher.
#
# Run this to fix "fcitx5 doesn't change input layout".

set -uo pipefail   # no -e to allow continues

echo "=== Fixing fcitx5 for physical keyboard / full character input ==="
echo ""

echo "[1/6] Stopping keyboard-monitor..."
systemctl --user stop keyboard-monitor 2>/dev/null || true

echo "[2/6] Killing stale processes..."
pkill -x fcitx5 2>/dev/null || true
pkill -x fcitx5-wayland-launcher 2>/dev/null || true
pkill -x maliit-keyboard 2>/dev/null || true
pkill -x plasma-keyboard 2>/dev/null || true
sleep 1
pkill -9 -x fcitx5 2>/dev/null || true
pkill -9 -x fcitx5-wayland-launcher 2>/dev/null || true
pkill -9 -x maliit-keyboard 2>/dev/null || true
sleep 1

echo "[3/6] Restarting fcitx5 via autostart unit..."
systemctl --user restart app-org.fcitx.Fcitx5@autostart.service
sleep 3

if ! pgrep -x fcitx5 >/dev/null; then
    echo "WARNING: fcitx5 not running after unit restart. Check logs."
else
    echo "  fcitx5 running (PID $(pgrep -x fcitx5))"
fi

echo "[4/6] Setting kwinrc for fcitx5 mode (using working org.fcitx.Fcitx5.desktop)..."
# Use || true to not fail the script
kwriteconfig6 --file kwinrc --group Wayland --key InputMethod "/usr/share/applications/org.fcitx.Fcitx5.desktop" || kwriteconfig5 --file kwinrc --group Wayland --key InputMethod "/usr/share/applications/org.fcitx.Fcitx5.desktop" || true

kwriteconfig6 --file kwinrc --group VirtualKeyboard --key Enabled "false" || kwriteconfig5 --file kwinrc --group VirtualKeyboard --key Enabled "false" || true

kwriteconfig6 --file kwinrc --group VirtualKeyboard --key InterfaceName "org.fcitx.Fcitx5.Keyboard1" || kwriteconfig5 --file kwinrc --group VirtualKeyboard --key InterfaceName "org.fcitx.Fcitx5.Keyboard1" || true

# Delete Preferred to avoid maliit preference
kwriteconfig6 --file kwinrc --group VirtualKeyboard --key PreferredVirtualKeyboard --delete || kwriteconfig5 --file kwinrc --group VirtualKeyboard --key PreferredVirtualKeyboard --delete || true

kwriteconfig6 --file kwinrc --group Wayland --key VirtualKeyboardEnabled "true" || kwriteconfig5 --file kwinrc --group Wayland --key VirtualKeyboardEnabled "true" || true

# Notify
busctl --user emit /kwinrc org.kde.kconfig.notify ConfigChanged "a{saay}" 1 Wayland 1 11 73 110 112 117 116 77 101 116 104 111 100 2>/dev/null || true
qdbus org.kde.KWin /KWin reconfigure 2>/dev/null || true
sleep 1

echo "  IM now: $(kreadconfig5 --file kwinrc --group Wayland --key InputMethod 2>/dev/null || echo unknown)"

echo "[5/6] Setting IM environment variables (for terminals, XWayland, Qt/GTK apps)..."
mkdir -p ~/.config/environment.d
cat > ~/.config/environment.d/99-fcitx5.conf << 'ENV'
QT_IM_MODULE=fcitx
XMODIFIERS=@im=fcitx
GTK_IM_MODULE=fcitx
ENV
echo "  ~/.config/environment.d/99-fcitx5.conf created/updated."

echo "[6/6] Restarting keyboard-monitor..."
systemctl --user restart keyboard-monitor
sleep 2
echo "  Monitor: $(systemctl --user is-active keyboard-monitor)"

echo ""
echo "=== Fix applied! ==="
echo ""
echo "For THIS shell to pick up IM modules right now:"
echo "  export QT_IM_MODULE=fcitx"
echo "  export XMODIFIERS=@im=fcitx"
echo "  export GTK_IM_MODULE=fcitx"
echo ""
echo "IMPORTANT:"
echo "  - Restart your terminal (and other apps) to pick up the new env vars and IM."
echo "  - Focus a text input field."
echo "  - Press SHIFT+SPACE to toggle fcitx5 layout (should now switch to Hangul/Korean)."
echo ""
echo "Verify:"
echo "  fcitx5-remote -n   # after focus, should show e.g. 'hangul' or current IM"
echo "  fcitx5-configtool  # ensure 'hangul' is enabled in your group, and Shift+space is a TriggerKey"
echo ""
echo "Logs for troubleshooting:"
echo "  journalctl --user -u app-org.fcitx.Fcitx5@autostart.service -f"
echo "  tail -f ~/.local/share/keyboard-switch.log"
echo ""
echo "Re-run this script if it breaks again."
