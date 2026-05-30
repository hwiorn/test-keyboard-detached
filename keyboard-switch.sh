#!/bin/bash

# Surface Pro 키보드 자동 전환 스크립트
# 키보드 상태에 따라 KDE VirtualKeyboard를 maliit 또는 fcitx5로 전환

LOG_FILE="$HOME/.local/share/keyboard-switch.log"
LOCK_FILE="/tmp/keyboard-switch.lock"

log_message() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $1" >> "$LOG_FILE"
}

cleanup() {
    rm -f "$LOCK_FILE"
    exit 0
}

trap cleanup EXIT INT TERM

# 중복 실행 방지
if [ -f "$LOCK_FILE" ]; then
    log_message "Script already running, exiting"
    exit 1
fi
touch "$LOCK_FILE"

# 태블릿 모드 감지 함수
detect_tablet_mode() {
    # 방법 1: Surface Tablet Mode Switch 확인
    local tablet_switch_events=$(cat /proc/bus/input/devices | grep -A 5 "Tablet Mode Switch")

    if [ -n "$tablet_switch_events" ]; then
        local event_file=$(echo "$tablet_switch_events" | grep "Handlers=" | sed 's/.*event\([0-9]*\).*/\/dev\/input\/event\1/')
        log_message "DEBUG: Tablet mode switch found at $event_file"

        # event 파일에서 상태 읽기 (간단한 방법)
        if [ -r "$event_file" ]; then
            # 태블릿 모드 스위치 상태 확인 (더 정교한 방법 필요)
            log_message "DEBUG: Checking tablet mode switch state"
        fi
    fi

    # 방법 2: 화면 회전 상태로 태블릿 모드 추정
    if command -v kscreen-doctor &> /dev/null; then
        local rotation_info=$(kscreen-doctor -o 2>/dev/null | grep -i "rotation" | head -1)
        log_message "DEBUG: Screen rotation info: $rotation_info"

        # Rotation: 1이면 세로 모드 (태블릿 모드 가능성 높음)
        if echo "$rotation_info" | grep -q "Rotation.*[13]"; then
            log_message "DEBUG: Portrait mode detected - likely tablet mode"
            return 0  # 태블릿 모드로 판단
        fi
    fi

    # 방법 3: KDE Plasma 태블릿 모드 설정 확인
    local kde_tablet_mode=$(kreadconfig5 --file kwinrc --group TabletMode --key UserMode 2>/dev/null)
    if [ "$kde_tablet_mode" = "true" ]; then
        log_message "DEBUG: KDE tablet mode is enabled"
        return 0
    fi

    # 방법 4: 가속도계 데이터로 기울임 감지 (선택적)
    if [ -f "/sys/bus/iio/devices/iio:device6/in_rot_from_north_tilt_comp_raw" ]; then
        local tilt_raw=$(cat "/sys/bus/iio/devices/iio:device6/in_rot_from_north_tilt_comp_raw" 2>/dev/null)
        log_message "DEBUG: Device tilt data: $tilt_raw"
        # 특정 기울임 임계값으로 태블릿 모드 판단 가능 (추후 구현)
    fi

    log_message "DEBUG: No tablet mode indicators found"
    return 1  # 태블릿 모드 아님
}

# 물리적 키보드 사용 가능 여부 감지 함수 (태블릿 모드 고려)
detect_physical_keyboard() {
    # Surface Pro Type Cover나 일반 키보드 감지
    local devices_output=$(cat /proc/bus/input/devices)

    # kbd 핸들러를 가진 실제 키보드 장치 찾기 (awk paragraph mode로 블록 단위 파싱)
    local keyboard_devices=$(printf '%s' "$devices_output" | awk 'BEGIN{RS=""; FS="\n"} /H:.*kbd/' | grep "^N:")

    log_message "DEBUG: Found keyboard devices: $(echo "$keyboard_devices" | tr '\n' ';')"

    # 키보드 장치가 없으면 바로 반환
    local has_surface_keyboard=false
    local has_external_keyboard=false

    # Surface 키보드 확인
    if echo "$keyboard_devices" | grep -i -E "(Microsoft Surface.*Keyboard|Type.?Cover)" > /dev/null; then
        has_surface_keyboard=true
        log_message "DEBUG: Surface keyboard device found"
    fi

    # 일반 외부 키보드 확인 (Power Button, PC Speaker 등 제외)
    if echo "$keyboard_devices" | grep -i "keyboard" | grep -v -i "power\|speaker\|video\|acpi\|gpio" > /dev/null; then
        has_external_keyboard=true
        log_message "DEBUG: External keyboard device found"
    fi

    # 키보드 장치가 아예 없으면 사용 불가
    if [ "$has_surface_keyboard" = false ] && [ "$has_external_keyboard" = false ]; then
        log_message "DEBUG: No keyboard devices found"
        return 1
    fi

    # Surface 키보드만 있는 경우 태블릿 모드 확인
    if [ "$has_surface_keyboard" = true ] && [ "$has_external_keyboard" = false ]; then
        # 태블릿 모드 감지 (Type Cover가 뒤로 접혀있는 상태)
        if detect_tablet_mode; then
            log_message "DEBUG: Surface keyboard found but in tablet mode (folded back or rotated)"
            return 1  # 태블릿 모드에서는 키보드 사용 불가
        else
            log_message "DEBUG: Surface keyboard found and usable (normal laptop mode)"
            return 0  # Surface 키보드 사용 가능
        fi
    fi

    # 외부 키보드가 있으면 항상 사용 가능
    if [ "$has_external_keyboard" = true ]; then
        log_message "DEBUG: External keyboard available"
        return 0
    fi

    log_message "DEBUG: No usable keyboard detected"
    return 1
}

# KDE VirtualKeyboard 설정 변경
set_virtual_keyboard() {
    local backend="$1"
    log_message "Setting virtual keyboard to: $backend"

    case "$backend" in
        "maliit")
            # fcitx5 완전 중지
            log_message "Stopping fcitx5 processes"
            systemctl --user stop fcitx5 2>/dev/null
            pkill -f fcitx5-wayland-launcher 2>/dev/null
            pkill -f fcitx5 2>/dev/null
            sleep 1

            # 환경 변수 설정
            export QT_IM_MODULE=maliit
            export GTK_IM_MODULE=maliit

            # maliit으로 전환
            kwriteconfig5 --file kwinrc --group VirtualKeyboard --key Enabled true
            kwriteconfig5 --file kwinrc --group VirtualKeyboard --key InterfaceName org.maliit.Server

            # maliit 서버 시작 (올바른 순서)
            log_message "Starting maliit services"

            # 1. maliit-server를 먼저 시작
            if ! pgrep -f maliit-server > /dev/null; then
                log_message "Starting maliit-server"
                # maliit-server를 적절한 환경에서 시작
                QT_QPA_PLATFORM=wayland nohup maliit-server > ~/.local/share/maliit-server.log 2>&1 &
                sleep 3  # 서버 시작 대기 시간 증가
            fi

            # 2. D-Bus 서비스가 준비될 때까지 대기
            local attempts=0
            while [ $attempts -lt 10 ]; do
                if qdbus org.maliit.server > /dev/null 2>&1; then
                    log_message "maliit D-Bus service is ready"
                    break
                fi
                attempts=$((attempts + 1))
                sleep 1
            done

            # 3. maliit-keyboard UI 시작
            if command -v maliit-keyboard &> /dev/null; then
                if ! pgrep -f maliit-keyboard > /dev/null; then
                    log_message "Starting maliit-keyboard UI"
                    QT_QPA_PLATFORM=wayland nohup maliit-keyboard > ~/.local/share/maliit-keyboard.log 2>&1 &
                    sleep 1
                fi
            fi
            ;;
        "fcitx5")
            # maliit 완전 중지
            log_message "Stopping maliit processes"
            pkill -f maliit-keyboard 2>/dev/null
            pkill -f maliit-server 2>/dev/null
            sleep 1

            # 환경 변수 설정
            export QT_IM_MODULE=fcitx5
            export GTK_IM_MODULE=fcitx5

            # fcitx5로 전환
            kwriteconfig5 --file kwinrc --group VirtualKeyboard --key Enabled true
            kwriteconfig5 --file kwinrc --group VirtualKeyboard --key InterfaceName org.fcitx.Fcitx5.Keyboard1

            # fcitx5 시작
            if ! pgrep -f fcitx5 > /dev/null; then
                log_message "Starting fcitx5"
                systemctl --user start fcitx5 2>/dev/null || {
                    nohup /usr/lib/fcitx5-wayland-launcher --reopen > /dev/null 2>&1 &
                }
                sleep 1
            fi
            ;;
    esac

    # KWin 재시작하여 설정 적용
    log_message "Reconfiguring KWin to apply changes"
    qdbus org.kde.KWin /KWin reconfigure 2>/dev/null

    # 설정 적용 대기
    sleep 2

    # 최종 상태 확인
    local final_interface=$(kreadconfig5 --file kwinrc --group VirtualKeyboard --key InterfaceName 2>/dev/null)
    log_message "Final VirtualKeyboard interface: $final_interface"
}

# 현재 상태 확인 (디버그 정보 포함)
get_current_backend() {
    local interface_name=$(kreadconfig5 --file kwinrc --group VirtualKeyboard --key InterfaceName 2>/dev/null)
    local fcitx5_running=$(pgrep -f fcitx5 > /dev/null && echo "yes" || echo "no")
    local maliit_running=$(pgrep -f maliit-server > /dev/null && echo "yes" || echo "no")

    log_message "DEBUG: KDE InterfaceName='$interface_name', fcitx5_running=$fcitx5_running, maliit_running=$maliit_running"

    if echo "$interface_name" | grep -q "maliit"; then
        echo "maliit"
    elif echo "$interface_name" | grep -q "fcitx"; then
        echo "fcitx5"
    elif [ "$fcitx5_running" = "yes" ]; then
        echo "fcitx5"
    elif [ "$maliit_running" = "yes" ]; then
        echo "maliit"
    else
        echo "unknown"
    fi
}

# 메인 로직
main() {
    local current_backend=$(get_current_backend)
    log_message "Current backend: $current_backend"

    if detect_physical_keyboard; then
        log_message "Physical keyboard detected"
        if [ "$current_backend" != "fcitx5" ]; then
            log_message "Switching to fcitx5"
            set_virtual_keyboard "fcitx5"
        fi
    else
        log_message "No physical keyboard detected"
        if [ "$current_backend" != "maliit" ]; then
            log_message "Switching to maliit"
            set_virtual_keyboard "maliit"
        fi
    fi
}

# 스크립트 실행
if [ "$1" = "--daemon" ]; then
    # 데몬 모드: 지속적 모니터링
    log_message "Starting keyboard monitor daemon"

    while true; do
        main
        sleep 5  # 5초마다 확인
    done
else
    # 일회성 실행
    main
fi