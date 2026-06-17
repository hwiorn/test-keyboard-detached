# Surface Pro 키보드 자동 전환 스크립트

Surface Pro에서 키보드 분리/부착 상태에 따라 KDE의 가상 키보드를 자동으로 전환하는 스크립트입니다.

## 기능

- **자동 감지**: 물리적 키보드(Type Cover 등) 연결 상태 감지
- **자동 전환**:
  - 키보드 없음 → **maliit** 가상 키보드로 전환
  - 키보드 있음 → **Fcitx 5** 입력기로 전환
- **백그라운드 모니터링**: systemd 서비스로 지속적 감지

## 파일 구성

- `keyboard-switch.sh` - 메인 스크립트 (키보드 감지 및 전환)
- `keyboard-monitor.service` - systemd 사용자 서비스 파일
- `install.sh` - 자동 설치 스크립트

## 설치 방법

### 1. 의존성 설치

```bash
# Arch Linux
sudo pacman -S kde-cli-tools qt5-tools maliit-framework systemd

# Ubuntu/Debian
sudo apt install kde-cli-tools qttools5-dev-tools maliit-framework

# Fedora
sudo dnf install kde-cli-tools qt5-qttools maliit
```

( kwriteconfig6 / busctl 이 있으면 우선 사용. fcitx5 / maliit 관련은 배포판에 따라 다름 )

### 2. 스크립트 설치

```bash
./install.sh
```

## 사용법

### 수동 실행
```bash
./keyboard-switch.sh
```

### 서비스 관리
```bash
# 서비스 상태 확인
systemctl --user status keyboard-monitor

# 서비스 중지
systemctl --user stop keyboard-monitor

# 서비스 재시작
systemctl --user restart keyboard-monitor

# 서비스 비활성화
systemctl --user disable keyboard-monitor
```

### 로그 확인
```bash
# systemd 로그
journalctl --user -u keyboard-monitor -f

# 스크립트 로그 파일
tail -f ~/.local/share/keyboard-switch.log
```

### 수동 제어 / 디버그
- 기본적으로 **attach/detach "변경" 이 감지될 때만** 자동으로 fcitx5 <-> maliit 전환합니다.
  수동으로 System Settings → Virtual Keyboard 에서 바꾸거나 다른 도구로 InputMethod 를 바꿔도, 키보드가 attach 된 상태에서는 daemon 이 되돌리지 않습니다.
- 상세 디버그 로그를 보고 싶을 때:
  ```bash
  KEYBOARD_SWITCH_DEBUG=1 systemctl --user restart keyboard-monitor
  journalctl --user -u keyboard-monitor -f
  ```
- 테스트용 강제 (detach 시뮬레이션, daemon 중지 후):
  ```bash
  DEBUG_FORCE_NO_KBD=1 ./keyboard-switch.sh
  DEBUG_FORCE_PHYS_KBD=1 ./keyboard-switch.sh
  ```
- 완전 비활성화: `systemctl --user stop keyboard-monitor` (원하면 disable)

## 작동 원리

1. `/proc/bus/input/devices` + Surface sysfs state (`/sys/.../MSHW0510:.../state`) 로 키보드 attach/detach 및 tablet 모드 감지 (Type Cover detach 또는 뒤로 접음 시 "no physical")
2. **변경 감지 시에만** 자동 전환 (물리 키보드 presence 가 실제로 바뀔 때만 실행. 수동으로 설정을 바꿔도 attach/detach 전까지 유지됨)
3. 응답성: --daemon 모드에서 udevadm monitor (input subsystem) 또는 inotify (Surface state file)를 사용해 attach/detach/tablet flip 시 거의 즉시 반응 (최대 5초 폴링 폴백).
4. KDE 설정 변경 (Plasma 6+ 방식):
   - `kwriteconfig6` (또는 5) 로 `Wayland/InputMethod` 를 `com.github.maliit.keyboard.desktop` 또는 fcitx5 launcher 로 설정
   - `busctl emit` 으로 kconfig 변경 알림 (KWin이 즉시 반응)
   - `qdbus` reconfigure + VirtualKeyboard enabled 토글 + (maliit 시) forceActivate
5. DEBUG 로그는 `KEYBOARD_SWITCH_DEBUG=1` 로 제어 (기본은 최소 로그)

## 문제 해결

### 스크립트가 작동하지 않는 경우

1. **의존성 확인**:
   ```bash
   which kwriteconfig5 qdbus
   ```

2. **권한 확인**:
   ```bash
   ls -la keyboard-switch.sh
   # -rwxr-xr-x 여야 함
   ```

3. **로그 확인**:
   ```bash
   cat ~/.local/share/keyboard-switch.log
   ```

### 키보드 감지가 안 되는 경우

```bash
# 현재 입력 장치 확인
cat /proc/bus/input/devices | grep -A 4 -B 4 "keyboard"

# 키보드 연결/분리 후 변화 확인
./keyboard-switch.sh
tail ~/.local/share/keyboard-switch.log
```

## 제거 방법

```bash
systemctl --user stop keyboard-monitor
systemctl --user disable keyboard-monitor
rm ~/.config/systemd/user/keyboard-monitor.service
systemctl --user daemon-reload
rm -f ~/.local/share/keyboard-switch.log
```

## 지원 환경

- **OS**: Linux (Wayland 환경 권장)
- **Desktop**: KDE Plasma
- **Device**: Surface Pro 시리즈
- **Keyboard**: Type Cover, 블루투스 키보드 등
## fcitx5 입력이 안 될 때 (터미널에서 모든 문자 입력하기)

물리 키보드가 붙어 있을 때 fcitx5 한국어 입력 (SHIFT+SPACE 전환)이 안 되거나,
launcher를 직접 실행하면 "Failed to create wayland connection" 에러가 날 수 있습니다.

이럴 때는 프로젝트에 포함된 헬퍼 스크립트를 사용하세요:

```bash
./fix-fcitx5.sh
```

이 스크립트는:
- 모든 stale fcitx5 / maliit / launcher 프로세스 정리
- 안정적인 fcitx5 autostart unit 재시작 (hangul addon 로드됨)
- kwinrc를 fcitx5 모드로 강제 설정 (PreferredVirtualKeyboard 정리 등)
- keyboard-monitor 재시작 (물리 키보드 붙은 동안 fcitx5 유지)

실행 후:
1. 터미널이나 텍스트 입력 필드에 포커스
2. **SHIFT+SPACE** 로 fcitx5 한국어(한글) 전환 테스트
3. 모든 문자 (영어 + 한국어) 입력 가능해야 함

문제가 계속되면 로그 확인:
```bash
journalctl --user -u app-org.fcitx.Fcitx5@autostart.service -f
tail -f ~/.local/share/keyboard-switch.log
```

이 스크립트는 언제든지 안전하게 다시 실행할 수 있습니다.
