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

# 메인 설치 프로세스
main() {
    echo "=== Surface Pro 키보드 자동 전환 스크립트 설치 ==="
    echo ""

    # 단계별 설치
    check_dependencies || exit 1
    echo ""

    setup_logging
    setup_permissions
    install_systemd_service
    enable_service
    echo ""

    verify_installation || exit 1
    show_usage
}

# 설치 실행
main "$@"