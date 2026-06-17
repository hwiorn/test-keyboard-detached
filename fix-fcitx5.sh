#!/bin/bash
#
# fix-fcitx5.sh — repair the fcitx5 + maliit input setup to the launcher-based
# Wayland architecture (the one that makes Korean work in ALL apps AND keeps the
# maliit on-screen keyboard working, with no input lag).
#
# Architecture (see README / install.sh setup_input_method):
#   - KWin runs fcitx5 as its Wayland input method via fcitx5-wayland-launcher
#     (NOT a standalone fcitx5 autostart — two fcitx instances conflict).
#   - Apps reach the input method through QT_IM_MODULES="wayland;fcitx" (Qt) and
#     gtk-im-module=fcitx (GTK), so text-input-v3 apps use Wayland (maliit works)
#     and others fall back to the fcitx client module.
#   - keyboard-switch.sh swaps [Wayland] InputMethod between the fcitx5 launcher
#     and maliit on attach/detach, keeping VirtualKeyboard ENABLED in both modes.
#
# Run this if input method switching breaks. Most of it is runtime; the env/gtk
# parts only take effect after a re-login.

set -uo pipefail

KW="kwriteconfig6"; command -v kwriteconfig6 >/dev/null 2>&1 || KW="kwriteconfig5"
LAUNCHER="/usr/share/applications/fcitx5-wayland-launcher.desktop"

echo "=== Repairing fcitx5/maliit launcher-based Wayland setup ==="

echo "[1/6] Stopping keyboard-monitor..."
systemctl --user stop keyboard-monitor 2>/dev/null || true

echo "[2/6] Killing stray input-method processes..."
pkill -x maliit-keyboard 2>/dev/null || true
pkill -x fcitx5 2>/dev/null || true
pkill -x fcitx5-wayland-launcher 2>/dev/null || true
sleep 1

echo "[3/6] Disabling standalone fcitx5 autostart (conflicts with the launcher)..."
systemctl --user mask app-org.fcitx.Fcitx5@autostart.service 2>/dev/null || true
if [ -f /etc/xdg/autostart/org.fcitx.Fcitx5.desktop ]; then
    mkdir -p "$HOME/.config/autostart"
    cp /etc/xdg/autostart/org.fcitx.Fcitx5.desktop "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop"
    grep -q '^Hidden=' "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop" \
        && sed -i 's/^Hidden=.*/Hidden=true/' "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop" \
        || printf 'Hidden=true\n' >> "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop"
fi

echo "[4/6] Writing IM environment (QT_IM_MODULES + gtk-im-module)..."
mkdir -p "$HOME/.config/environment.d"
# Remove any stale SINGULAR QT_IM_MODULE/GTK_IM_MODULE that would break maliit.
rm -f "$HOME/.config/environment.d/99-fcitx5.conf.disabled-bak" 2>/dev/null || true
cat > "$HOME/.config/environment.d/99-fcitx5.conf" << 'ENV'
QT_IM_MODULES=wayland;fcitx
XMODIFIERS=@im=fcitx
ENV
for gf in "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"; do
    mkdir -p "$(dirname "$gf")"
    [ -f "$gf" ] || printf '[Settings]\n' > "$gf"
    grep -q '^\[Settings\]' "$gf" || printf '[Settings]\n' >> "$gf"
    if grep -q '^gtk-im-module=' "$gf"; then
        sed -i 's/^gtk-im-module=.*/gtk-im-module=fcitx/' "$gf"
    else
        sed -i '0,/^\[Settings\]/s//[Settings]\ngtk-im-module=fcitx/' "$gf"
    fi
done

echo "[5/6] Setting KWin: launcher input method + VirtualKeyboard enabled..."
$KW --file kwinrc --group Wayland --key InputMethod "$LAUNCHER"
$KW --file kwinrc --group Wayland --key VirtualKeyboardEnabled "true"
$KW --file kwinrc --group VirtualKeyboard --key Enabled "true"
$KW --file kwinrc --group VirtualKeyboard --key PreferredVirtualKeyboard --delete 2>/dev/null || true
busctl --user emit /kwinrc org.kde.kconfig.notify ConfigChanged "a{saay}" 1 Wayland 1 11 73 110 112 117 116 77 101 116 104 111 100 2>/dev/null || true
qdbus org.kde.KWin /KWin reconfigure 2>/dev/null || true
sleep 1
qdbus org.kde.KWin /VirtualKeyboard org.freedesktop.DBus.Properties.Set org.kde.kwin.VirtualKeyboard enabled true 2>/dev/null || true

echo "[6/6] Restarting keyboard-monitor..."
systemctl --user restart keyboard-monitor
sleep 1
echo "  Monitor: $(systemctl --user is-active keyboard-monitor)"
echo "  InputMethod: $($KW --file kwinrc --group Wayland --key InputMethod 2>/dev/null || true)"

cat << 'EOF'

=== Done ===
Notes:
  - The env/gtk changes (QT_IM_MODULES, gtk-im-module) only take effect after a
    LOG OUT / LOG IN. The KWin parts apply immediately.
  - Focus a text field and press your fcitx toggle (e.g. Shift+Space / Hangul).
  - Do NOT press "Restart" in the fcitx5 tray menu (KWin owns the launcher).
EOF
