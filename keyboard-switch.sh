#!/bin/bash

# Surface Pro 키보드 자동 전환 스크립트
# 키보드 상태에 따라 KDE VirtualKeyboard를 maliit 또는 fcitx5로 전환

LOG_FILE="$HOME/.local/share/keyboard-switch.log"
LOCK_FILE="/tmp/keyboard-switch.lock"

log_message() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $1" >> "$LOG_FILE"
}

# Verbose debug logging. Enable with: KEYBOARD_SWITCH_DEBUG=1 ./keyboard-switch.sh or in service env
debug_log() {
    if [ "${KEYBOARD_SWITCH_DEBUG:-0}" = "1" ]; then
        log_message "DEBUG: $1"
    fi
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
    # Surface Pro 전용: sysfs state 파일로 가장 신뢰성 있게 감지 (laptop vs tablet)
    # "laptop" means the Type Cover is in normal position and the physical keyboard is usable.
    # We trust the hardware state file over KDE's [TabletMode] UserMode (which can be a side-effect
    # of the current input method / VK setting and creates feedback loops with the script).
    local state_file="/sys/devices/platform/MSHW0510:00/01:26:01:00:01/state"
    if [ -r "$state_file" ]; then
        local tstate=$(cat "$state_file" 2>/dev/null | tr -d ' \n\r')
        # Measured sysfs state values on Surface Pro 10:
        #   laptop        -> Type Cover in normal position, physical keyboard usable
        #   disconnected  -> Type Cover physically detached
        #   folded-back   -> Type Cover folded behind the screen (tablet posture)
        # Only "laptop" means the keyboard is usable; ANY other non-empty state
        # (disconnected/folded-back/tablet/future values) means it is not.
        # NOTE: KWin's tabletModeChanged signal does NOT fire on this hardware for
        # either detach or fold-back (measured), so this sysfs file is the only
        # reliable signal — do not rely on org.kde.KWin.TabletModeManager here.
        if [ -n "$tstate" ]; then
            if [ "$tstate" = "laptop" ]; then
                debug_log "Surface laptop state via sysfs (physical keyboard usable)"
                return 1  # physical keyboard usable
            else
                debug_log "Surface non-laptop state via sysfs ('$tstate' = detached/folded/tablet → keyboard not usable)"
                return 0  # 태블릿/분리/접힘 → physical keyboard not usable
            fi
        fi
    fi

    # 방법 1: Surface Tablet Mode Switch 확인 (이벤트 파일 직접 읽기는 권한 문제로 생략, state로 대체)
    local tablet_switch_events=$(cat /proc/bus/input/devices | grep -A 5 "Tablet Mode Switch" 2>/dev/null)

    if [ -n "$tablet_switch_events" ]; then
        local event_file=$(echo "$tablet_switch_events" | grep "Handlers=" | sed 's/.*event\([0-9]*\).*/\/dev\/input\/event\1/')
        debug_log "Tablet mode switch device present at $event_file (state read via sysfs preferred)"
    fi

    # 방법 2: 화면 회전 상태로 태블릿 모드 추정 (보조 정보, Surface 에서는 sysfs state 가 우선이므로 여기서는 return 하지 않음)
    if command -v kscreen-doctor &> /dev/null; then
        local rotation_info=$(kscreen-doctor -o 2>/dev/null | grep -i "rotation" | head -1)
        debug_log "Screen rotation info: $rotation_info"

        # Rotation: 1/3 은 portrait 일 수 있으나, laptop 상태에서 정상일 수 있으므로 단독으로 tablet 판단하지 않음.
        # (Surface 의 경우 상단 sysfs state 로 이미 처리됨. 다른 기기에서 필요시 KDE TabletMode 설정과 함께 사용)
        if echo "$rotation_info" | grep -q "Rotation.*[13]"; then
            debug_log "Portrait rotation observed (not using as sole tablet indicator)"
        fi
    fi

    # 방법 3: KDE Plasma 태블릿 모드 설정 확인
    local kde_tablet_mode=$(kreadconfig5 --file kwinrc --group TabletMode --key UserMode 2>/dev/null)
    if [ "$kde_tablet_mode" = "true" ]; then
        debug_log "KDE tablet mode is enabled"
        return 0
    fi

    # 방법 4: 가속도계 데이터로 기울임 감지 (선택적)
    if [ -f "/sys/bus/iio/devices/iio:device6/in_rot_from_north_tilt_comp_raw" ]; then
        local tilt_raw=$(cat "/sys/bus/iio/devices/iio:device6/in_rot_from_north_tilt_comp_raw" 2>/dev/null)
        debug_log "Device tilt data: $tilt_raw"
        # 특정 기울임 임계값으로 태블릿 모드 판단 가능 (추후 구현)
    fi

    debug_log "No tablet mode indicators found"
    return 1  # 태블릿 모드 아님
}

# 물리적 키보드 사용 가능 여부 감지 함수 (태블릿 모드 고려)
detect_physical_keyboard() {
    # DEBUG override for testing (e.g. DEBUG_FORCE_NO_KBD=1 ./keyboard-switch.sh )
    if [ -n "${DEBUG_FORCE_NO_KBD:-}" ]; then
        debug_log "DEBUG_FORCE_NO_KBD set, forcing no physical keyboard (tablet mode simulation)"
        return 1
    fi
    if [ -n "${DEBUG_FORCE_PHYS_KBD:-}" ]; then
        debug_log "DEBUG_FORCE_PHYS_KBD set, forcing physical keyboard present"
        return 0
    fi

    # Surface Pro Type Cover나 일반 키보드 감지
    local devices_output=$(cat /proc/bus/input/devices)

    # kbd 핸들러를 가진 실제 키보드 장치 찾기 (awk paragraph mode로 블록 단위 파싱)
    local keyboard_devices=$(printf '%s' "$devices_output" | awk 'BEGIN{RS=""; FS="\n"} /H:.*kbd/' | grep "^N:")

    debug_log "Found keyboard devices: $(echo "$keyboard_devices" | tr '\n' ';')"

    # 키보드 장치가 없으면 바로 반환
    local has_surface_keyboard=false
    local has_external_keyboard=false

    # Surface 키보드 확인 (detach 가능한 Type Cover / Surface Keyboard)
    if echo "$keyboard_devices" | grep -i -E "(Microsoft Surface.*Keyboard|Type.?Cover|045E:09B0 Keyboard)" > /dev/null; then
        has_surface_keyboard=true
        debug_log "Surface keyboard device found"
    fi

    # 일반 외부 키보드 확인 (Power Button, PC Speaker, gpio, Surface 내장 디바이스 등 제외)
    if echo "$keyboard_devices" | grep -i "keyboard" | grep -v -i -E "power|speaker|video|acpi|gpio|Microsoft Surface" > /dev/null; then
        has_external_keyboard=true
        debug_log "External keyboard device found"
    fi

    # 키보드 장치가 아예 없으면 사용 불가
    if [ "$has_surface_keyboard" = false ] && [ "$has_external_keyboard" = false ]; then
        debug_log "No keyboard devices found"
        return 1
    fi

    # Surface 키보드만 있는 경우 태블릿 모드 확인
    if [ "$has_surface_keyboard" = true ] && [ "$has_external_keyboard" = false ]; then
        # 태블릿 모드 감지 (Type Cover가 뒤로 접혀있는 상태 또는 물리적으로 detach된 상태)
        if detect_tablet_mode; then
            debug_log "Surface keyboard found but in tablet mode (folded back or rotated or detached)"
            return 1  # 태블릿 모드에서는 키보드 사용 불가
        else
            debug_log "Surface keyboard found and usable (normal laptop mode)"
            return 0  # Surface 키보드 사용 가능
        fi
    fi

    # 외부 키보드가 있으면 항상 사용 가능
    if [ "$has_external_keyboard" = true ]; then
        debug_log "External keyboard available"
        return 0
    fi

    debug_log "No usable keyboard detected"
    return 1
}

# kwriteconfig helper (prefer kwriteconfig6 for Plasma 6, fallback to 5)
write_kwin_config() {
    local key="$1"
    local value="$2"
    local group="$3"
    if command -v kwriteconfig6 &> /dev/null; then
        if [ "$value" = "__DELETE__" ]; then
            kwriteconfig6 --file kwinrc --group "$group" --key "$key" --delete
        else
            kwriteconfig6 --file kwinrc --group "$group" --key "$key" "$value"
        fi
    else
        if [ "$value" = "__DELETE__" ]; then
            kwriteconfig5 --file kwinrc --group "$group" --key "$key" --delete
        else
            kwriteconfig5 --file kwinrc --group "$group" --key "$key" "$value"
        fi
    fi
}

# KDE VirtualKeyboard 설정 변경 (maliit virtual keyboard <-> fcitx5)
# Plasma 6+ 의 switch-virtual-keyboard.sh 방식(kwriteconfig6 + busctl notify)을 따름
set_virtual_keyboard() {
    local backend="$1"
    log_message "Setting virtual keyboard to: $backend"

    local maliit_desktop="com.github.maliit.keyboard.desktop"
    local fcitx_desktop="org.fcitx.Fcitx5.desktop"

    # 1단계: kwinrc config 작성 (Wayland InputMethod 가 핵심)
    case "$backend" in
        "maliit")
            write_kwin_config "InputMethod" "/usr/share/applications/$maliit_desktop" "Wayland"
            write_kwin_config "Enabled" "true" "VirtualKeyboard"
            write_kwin_config "PreferredVirtualKeyboard" "maliit-keyboard" "VirtualKeyboard"
            write_kwin_config "VirtualKeyboardEnabled" "true" "Wayland"
            ;;
        "fcitx5")
            write_kwin_config "InputMethod" "/usr/share/applications/$fcitx_desktop" "Wayland"
            write_kwin_config "Enabled" "false" "VirtualKeyboard"
            write_kwin_config "InterfaceName" "org.fcitx.Fcitx5.Keyboard1" "VirtualKeyboard"
            write_kwin_config "VirtualKeyboardEnabled" "true" "Wayland"
            # Clear any lingering PreferredVirtualKeyboard from maliit mode so KWin doesn't prefer maliit VK when fcitx5 is active
            write_kwin_config "PreferredVirtualKeyboard" "__DELETE__" "VirtualKeyboard"
            ;;
    esac

    # 2단계: kconfig 변경 알림 (KWin이 즉시 반응하도록 busctl emit)
    # 이 emit 이 없으면 KWin이 새 InputMethod를 인식/시작하지 않을 수 있음 (업데이트 후 깨진 원인 중 하나)
    log_message "Notifying KWin of kwinrc Wayland/InputMethod change via busctl"
    busctl --user emit /kwinrc org.kde.kconfig.notify ConfigChanged \
        "a{saay}" 1 Wayland 1 11 73 110 112 117 116 77 101 116 104 111 100 2>/dev/null || true
    sleep 0.3

    # 3단계: reconfigure 로 KWin 내부 상태 갱신 (보조)
    log_message "Reconfiguring KWin"
    qdbus org.kde.KWin /KWin reconfigure 2>/dev/null || true
    sleep 0.3

    # 4단계: VirtualKeyboard enabled 를 backend 에 맞게 flip 해서 KWin의 vkbd provider 재시작 유도
    # maliit 모드에서는 enabled=true 로 on-screen keyboard 활성화
    if [ "$backend" = "maliit" ]; then
        log_message "Enabling VirtualKeyboard for maliit"
        qdbus org.kde.KWin /VirtualKeyboard org.freedesktop.DBus.Properties.Set \
            org.kde.kwin.VirtualKeyboard enabled true 2>/dev/null || true
        # Try to bring the on-screen keyboard up immediately if a text input is active
        qdbus org.kde.KWin /VirtualKeyboard org.kde.kwin.VirtualKeyboard.forceActivate 2>/dev/null || true
    else
        log_message "Disabling VirtualKeyboard (using fcitx5 input method)"
        qdbus org.kde.KWin /VirtualKeyboard org.freedesktop.DBus.Properties.Set \
            org.kde.kwin.VirtualKeyboard enabled false 2>/dev/null || true
    fi
    sleep 0.5

    # fcitx5 모드: KWin이 InputMethod desktop을 보고 launcher를 띄우도록 기대하지만,
    # 실제로는 Plasma의 fcitx5 autostart unit이 더 안정적으로 동작하는 경우가 많음.
    # launcher 직접 실행은 세션 환경이 완벽하지 않으면 "Failed to create wayland connection" 오류를 냄.
    # 따라서 fcitx5 모드에서는 해당 systemd user unit을 재시작하는 것을 선호.
    if [ "$backend" = "fcitx5" ]; then
        if ! pgrep -x fcitx5 > /dev/null; then
            log_message "Restarting fcitx5 autostart unit as fallback (more reliable than direct launcher)"
            systemctl --user restart app-org.fcitx.Fcitx5@autostart.service 2>/dev/null || true
            sleep 2
        fi
    fi

    local final_input_method=$(kreadconfig5 --file kwinrc --group Wayland --key InputMethod 2>/dev/null)
    log_message "Final InputMethod: $final_input_method"

    # Log KWin's runtime VirtualKeyboard state right after switching. This is the key
    # signal for diagnosing "switched to maliit but on-screen keyboard never appeared":
    #   enabled  - is the on-screen keyboard feature active?
    #   available- did KWin load an input-method backend (maliit)?
    #   visible  - is it actually drawn? (only true with a focused text input AND no usable HW keyboard)
    #   active   - is a text input present?
    local vk_enabled vk_available vk_visible vk_active
    vk_enabled=$(qdbus org.kde.KWin /VirtualKeyboard org.freedesktop.DBus.Properties.Get org.kde.kwin.VirtualKeyboard enabled 2>/dev/null)
    vk_available=$(qdbus org.kde.KWin /VirtualKeyboard org.freedesktop.DBus.Properties.Get org.kde.kwin.VirtualKeyboard available 2>/dev/null)
    vk_visible=$(qdbus org.kde.KWin /VirtualKeyboard org.freedesktop.DBus.Properties.Get org.kde.kwin.VirtualKeyboard visible 2>/dev/null)
    vk_active=$(qdbus org.kde.KWin /VirtualKeyboard org.freedesktop.DBus.Properties.Get org.kde.kwin.VirtualKeyboard active 2>/dev/null)
    log_message "KWin VirtualKeyboard state -> enabled=$vk_enabled available=$vk_available visible=$vk_visible active=$vk_active"
    if pgrep -x maliit-keyboard >/dev/null; then
        log_message "maliit-keyboard process: RUNNING"
    else
        log_message "maliit-keyboard process: not running"
    fi
}

# 현재 상태 확인 (디버그 정보 포함)
get_current_backend() {
    local input_method=$(kreadconfig5 --file kwinrc --group Wayland --key InputMethod 2>/dev/null)
    local fcitx5_running=$(pgrep -f fcitx5 > /dev/null && echo "yes" || echo "no")
    local vkbd_running=$(pgrep -f "plasma-keyboard\|maliit-keyboard\|maliit" > /dev/null && echo "yes" || echo "no")

    debug_log "Wayland InputMethod='$input_method', fcitx5_running=$fcitx5_running, vkbd_running=$vkbd_running"

    if echo "$input_method" | grep -qE "plasma\.keyboard|maliit|com\.github\.maliit"; then
        echo "maliit"
    elif echo "$input_method" | grep -q "fcitx"; then
        echo "fcitx5"
    elif [ "$fcitx5_running" = "yes" ]; then
        echo "fcitx5"
    elif [ "$vkbd_running" = "yes" ]; then
        echo "maliit"
    else
        echo "unknown"
    fi
}

# 메인 로직
# 이전 물리 키보드 상태를 추적해서 "변경"이 있을 때만 전환 (수동 스위치가 즉시 되돌려지지 않도록)
# 처음 실행(또는 last 파일 없음) 시에는 현재 상태에 맞게 한 번 설정
main() {
    local current_backend=$(get_current_backend)
    debug_log "Current backend: $current_backend"

    local phys_now=1
    if detect_physical_keyboard; then
        phys_now=0   # 0 = physical present
    fi

    # Pick a writable state dir. XDG_RUNTIME_DIR can be READ-ONLY under a hardened
    # systemd sandbox (ProtectSystem=strict without RuntimeDirectory), so we must
    # verify we can actually write, not just that mkdir -p "succeeds" on an existing dir.
    local state_dir=""
    local cand
    for cand in "${XDG_RUNTIME_DIR:+$XDG_RUNTIME_DIR/keyboard-switch}" "/tmp/keyboard-switch"; do
        [ -z "$cand" ] && continue
        # The write-probe runs in a subshell that redirects stderr FIRST, so a
        # redirection failure on a read-only fs (EROFS) is fully silent — otherwise
        # bash prints the failure to stderr before an inline 2>/dev/null takes effect.
        if mkdir -p "$cand" 2>/dev/null && ( exec 2>/dev/null; : > "$cand/.wtest" ); then
            rm -f "$cand/.wtest" 2>/dev/null
            state_dir="$cand"
            break
        fi
    done
    [ -z "$state_dir" ] && state_dir="/tmp"
    local last_file="$state_dir/last-phys"
    local last_phys=$(cat "$last_file" 2>/dev/null || echo "unknown")

    local should_switch=0
    if [ "$last_phys" = "unknown" ]; then
        log_message "First run or no previous state - will set backend for current detection (phys=$phys_now)"
        should_switch=1
    elif [ "$last_phys" != "$phys_now" ]; then
        log_message "Keyboard presence CHANGED (was $last_phys, now $phys_now) - performing auto switch"
        should_switch=1
    else
        debug_log "No change in physical presence (still $phys_now), skipping switch to allow manual control"
    fi

    if [ "$should_switch" = "1" ]; then
        if [ "$phys_now" -eq 0 ]; then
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
    fi

    # 현재 상태 저장 (다음 poll 에서 변화 감지용)
    echo "$phys_now" > "$last_file"
}

# 스크립트 실행
if [ "$1" = "--daemon" ]; then
    # 데몬 모드: 지속적 모니터링
    log_message "Starting keyboard monitor daemon"

    # 시스템 제공 switch-virtual-keyboard.service 와 충돌 방지 (tabletModeChanged 기반, detach 대응 안됨)
    # 우리의 input device + sysfs state 기반 감지가 detach/ tablet 을 더 정확히 처리
    systemctl --user stop switch-virtual-keyboard 2>/dev/null || true

    # NOTE: no `local` here — this is the top level of the script (inside an `if`),
    # not a function. `local` outside a function errors and leaves the var EMPTY,
    # which turned `timeout "$poll_interval"` into `timeout ""` (instant fail) and
    # made the daemon a CPU-burning busy-loop instead of waiting.
    state_file="/sys/devices/platform/MSHW0510:00/01:26:01:00:01/state"
    poll_interval=5

    # Cheap fingerprint of the two signals that, on this hardware, change within ~0.2s
    # of a physical attach/detach/fold:
    #   - the SAM tablet-state file ("laptop" / "tablet" / "disconnected")
    #   - the number of kbd-handler input devices (drops when the Type Cover is removed)
    # Measured fact: udevadm monitor does NOT emit an input event for the SAM-attached
    # Type Cover detach, so the old udev-based wait degraded to a blind 5s poll. Polling
    # this fingerprint instead wakes main() within ~0.5s of the change.
    kbd_fingerprint() {
        printf '%s|%s' \
            "$(cat "$state_file" 2>/dev/null)" \
            "$(grep -c kbd /proc/bus/input/devices 2>/dev/null)"
    }

    while true; do
        main

        # Wait until a signal changes (≈0.5s latency) or poll_interval elapses as a
        # safety re-check (covers resume-from-sleep and anything the fingerprint misses).
        base_fp=$(kbd_fingerprint)
        i=0
        max=$(( poll_interval * 2 ))
        while [ "$i" -lt "$max" ]; do
            sleep 0.5
            i=$(( i + 1 ))
            [ "$(kbd_fingerprint)" != "$base_fp" ] && break
        done
    done
else
    # 일회성 실행
    main
fi