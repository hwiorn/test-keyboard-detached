#!/bin/bash

# Surface Pro 키보드 자동 전환 스크립트 설치

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_NAME="keyboard-monitor.service"
SYSTEMD_USER_DIR="$HOME/.config/systemd/user"

echo "Surface Pro 키보드 자동 전환 스크립트 설치를 시작합니다..."

# 필수 도구 확인
check_dependencies() {
    echo "의존성 확인 중..."

    local missing_deps=()

    if ! command -v kwriteconfig6 &> /dev/null && ! command -v kwriteconfig5 &> /dev/null; then
        missing_deps+=("kwriteconfig5 or kwriteconfig6 (kde-cli-tools / Plasma)")
    fi

    if ! command -v qdbus &> /dev/null; then
        missing_deps+=("qdbus (qt5-tools / qt6-tools)")
    fi

    if ! command -v busctl &> /dev/null; then
        missing_deps+=("busctl (systemd)")
    fi

    if [ ${#missing_deps[@]} -ne 0 ]; then
        echo "❌ 다음 의존성이 필요합니다:"
        printf '   %s\n' "${missing_deps[@]}"
        echo ""
        echo "Arch Linux에서 설치 방법:"
        echo "  sudo pacman -S kde-cli-tools qt5-tools systemd"
        echo ""
        echo "다른 배포판:"
        echo "  Ubuntu/Debian: sudo apt install kde-cli-tools qttools5-dev-tools"
        echo "  Fedora: sudo dnf install kde-cli-tools qt5-qttools"
        return 1
    fi

    echo "✅ 모든 의존성이 확인되었습니다."
    return 0
}

# systemd 사용자 서비스 설치
install_systemd_service() {
    echo "systemd 사용자 서비스 설치 중..."

    # systemd 사용자 디렉토리 생성
    mkdir -p "$SYSTEMD_USER_DIR"

    # 서비스 파일 복사
    cp "$SCRIPT_DIR/$SERVICE_NAME" "$SYSTEMD_USER_DIR/"

    # systemd 데몬 리로드
    systemctl --user daemon-reload

    echo "✅ systemd 서비스가 설치되었습니다."
}

# 로그 디렉토리 생성
setup_logging() {
    echo "로그 디렉토리 설정 중..."
    mkdir -p "$HOME/.local/share"
    echo "✅ 로그 디렉토리가 설정되었습니다."
}

# 권한 설정
setup_permissions() {
    echo "권한 설정 중..."
    chmod +x "$SCRIPT_DIR/keyboard-switch.sh"
    chmod +x "$SCRIPT_DIR/fix-fcitx5.sh" 2>/dev/null || true
    echo "✅ 실행 권한이 설정되었습니다."
}

# 서비스 활성화 및 시작
enable_service() {
    echo "서비스 활성화 중..."

    # 기존 서비스 중지 (있다면)
    systemctl --user stop keyboard-monitor 2>/dev/null || true

    # 서비스 활성화
    systemctl --user enable keyboard-monitor

    # 서비스 시작
    systemctl --user start keyboard-monitor

    # 시스템의 switch-virtual-keyboard.service 는 tabletModeChanged 신호만 보고,
    # 키보드 detach 상황을 제대로 커버하지 못하거나 충돌할 수 있으므로 중지
    systemctl --user stop switch-virtual-keyboard 2>/dev/null || true
    systemctl --user disable switch-virtual-keyboard 2>/dev/null || true

    echo "✅ 키보드 모니터 서비스가 시작되었습니다."
}

# 설치 상태 확인
verify_installation() {
    echo "설치 확인 중..."

    # 서비스 상태 확인
    if systemctl --user is-active keyboard-monitor &>/dev/null; then
        echo "✅ 서비스가 정상적으로 실행 중입니다."

        # 로그 파일 확인
        local log_file="$HOME/.local/share/keyboard-switch.log"
        if [ -f "$log_file" ]; then
            echo "📄 최근 로그:"
            tail -5 "$log_file" | sed 's/^/   /'
        fi
    else
        echo "❌ 서비스 실행에 문제가 있습니다."
        echo "디버그 정보:"
        systemctl --user status keyboard-monitor
        return 1
    fi
}

# 사용법 안내
show_usage() {
    echo ""
    echo "🎉 설치가 완료되었습니다!"
    echo ""
    echo "사용 가능한 명령어:"
    echo "  키보드 상태 수동 확인:"
    echo "    $SCRIPT_DIR/keyboard-switch.sh"
    echo ""
    echo "  서비스 상태 확인:"
    echo "    systemctl --user status keyboard-monitor"
    echo ""
    echo "  서비스 중지:"
    echo "    systemctl --user stop keyboard-monitor"
    echo ""
    echo "  서비스 재시작:"
    echo "    systemctl --user restart keyboard-monitor"
    echo ""
    echo "  로그 확인:"
    echo "    journalctl --user -u keyboard-monitor -f"
    echo "    또는: tail -f ~/.local/share/keyboard-switch.log"
    echo ""
    echo "제거 방법:"
    echo "  systemctl --user stop keyboard-monitor"
    echo "  systemctl --user disable keyboard-monitor"
    echo "  rm ~/.config/systemd/user/keyboard-monitor.service"
    echo "  systemctl --user daemon-reload"
}

# 입력기(fcitx5) Wayland 환경 구성 — 물리/가상 키보드 전환 + 모든 앱 한글의 핵심.
# 근거: Fcitx 공식 위키 "Using Fcitx 5 on Wayland" + 본 프로젝트 디버깅 결과.
setup_input_method() {
    echo "입력기(fcitx5) Wayland 환경 구성 중..."
    local kw="kwriteconfig6"; command -v kwriteconfig6 >/dev/null 2>&1 || kw="kwriteconfig5"

    # 1) Qt: 단수 QT_IM_MODULE=fcitx 가 아니라 복수 폴백 체인(QT_IM_MODULES="wayland;fcitx").
    #    Qt(6.8.2+) 가 Wayland text-input 을 먼저 쓰고(=maliit/launcher 통합), 미지원 앱만
    #    fcitx 클라이언트로 폴백. XMODIFIERS 는 XWayland 용.
    mkdir -p "$HOME/.config/environment.d"
    cat > "$HOME/.config/environment.d/99-fcitx5.conf" << 'ENV'
# Fcitx5 on KDE Plasma 6 Wayland (Qt 6.8.2+) — official fcitx wiki recommendation.
# Plural QT_IM_MODULES = fallback chain: Wayland text-input first (so maliit and
# the fcitx5 KWin launcher both work), fcitx client only as fallback for apps
# without text-input-v3 (e.g. terminals). Do NOT set singular QT_IM_MODULE or
# GTK_IM_MODULE here (GTK uses gtk settings.ini instead).
QT_IM_MODULES=wayland;fcitx
XMODIFIERS=@im=fcitx
ENV
    echo "  ~/.config/environment.d/99-fcitx5.conf (QT_IM_MODULES=wayland;fcitx)"

    # 2) GTK: 전역 GTK_IM_MODULE 대신 settings.ini 의 gtk-im-module=fcitx (gtk3/gtk4).
    local gf
    for gf in "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"; do
        mkdir -p "$(dirname "$gf")"
        if [ ! -f "$gf" ]; then printf '[Settings]\n' > "$gf"; fi
        grep -q '^\[Settings\]' "$gf" || printf '[Settings]\n' >> "$gf"
        if grep -q '^gtk-im-module=' "$gf"; then
            sed -i 's/^gtk-im-module=.*/gtk-im-module=fcitx/' "$gf"
        else
            sed -i '0,/^\[Settings\]/s//[Settings]\ngtk-im-module=fcitx/' "$gf"
        fi
        echo "  ${gf}: gtk-im-module=fcitx"
    done

    # 3) 독립 fcitx5 autostart 비활성화 — KWin launcher 가 fcitx5 를 띄우므로 둘이 충돌하면
    #    안 됨("another fcitx already running"). mask + XDG Hidden override 이중으로.
    systemctl --user mask app-org.fcitx.Fcitx5@autostart.service 2>/dev/null || true
    if [ -f /etc/xdg/autostart/org.fcitx.Fcitx5.desktop ]; then
        cp /etc/xdg/autostart/org.fcitx.Fcitx5.desktop "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop" 2>/dev/null || \
            { mkdir -p "$HOME/.config/autostart"; cp /etc/xdg/autostart/org.fcitx.Fcitx5.desktop "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop"; }
        grep -q '^Hidden=' "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop" \
            && sed -i 's/^Hidden=.*/Hidden=true/' "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop" \
            || printf 'Hidden=true\n' >> "$HOME/.config/autostart/org.fcitx.Fcitx5.desktop"
    fi
    echo "  standalone fcitx5 autostart 비활성화 (KWin launcher 가 구동)"

    # 4) KWin: fcitx5-wayland-launcher 를 입력법으로, VirtualKeyboard 활성.
    $kw --file kwinrc --group Wayland --key InputMethod "/usr/share/applications/fcitx5-wayland-launcher.desktop"
    $kw --file kwinrc --group Wayland --key VirtualKeyboardEnabled "true"
    $kw --file kwinrc --group VirtualKeyboard --key Enabled "true"
    busctl --user emit /kwinrc org.kde.kconfig.notify ConfigChanged "a{saay}" 1 Wayland 1 11 73 110 112 117 116 77 101 116 104 111 100 2>/dev/null || true
    qdbus org.kde.KWin /KWin reconfigure 2>/dev/null || true
    echo "✅ 입력기 환경 구성 완료 (적용에는 재로그인 필요)."
}

# 메인 설치 프로세스
main() {
    echo "=== Surface Pro 키보드 자동 전환 스크립트 설치 ==="
    echo ""

    # 단계별 설치
    check_dependencies || exit 1
    echo ""

    setup_logging
    setup_permissions
    setup_input_method
    install_systemd_service
    enable_service
    echo ""

    verify_installation || exit 1
    show_usage
}

# 설치 실행
main "$@"