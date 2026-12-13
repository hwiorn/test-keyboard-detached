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
- `fix-fcitx5.sh` - 입력기(한글) 구성 복구 헬퍼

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
git clone https://github.com/hwiorn/test-keyboard-detached.git
cd test-keyboard-detached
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
   - `kwriteconfig6` (또는 5) 로 `Wayland/InputMethod` 를 `com.github.maliit.keyboard.desktop` 또는 `fcitx5-wayland-launcher.desktop` 로 설정
   - `busctl emit` 으로 kconfig 변경 알림 (KWin이 즉시 반응)
   - `qdbus` reconfigure + (maliit 시) forceActivate
   - **VirtualKeyboard 는 두 모드 모두 enabled=true 로 유지** — maliit 와 fcitx5 launcher 둘 다
     KWin 의 "virtual keyboard" 이므로, fcitx5 모드에서 끄면 launcher 가 죽어 한글이 안 됨.
5. DEBUG 로그는 `KEYBOARD_SWITCH_DEBUG=1` 로 제어 (기본은 최소 로그)

## 입력기(한글) 구성 — 중요

키보드 전환과 **모든 앱의 한글 입력**을 동시에 만족시키는 핵심은 입력기 경로 설정입니다
(`install.sh` 의 `setup_input_method` 가 자동 구성, **재로그인 필요**). 근거: Fcitx 공식 위키
[Using Fcitx 5 on Wayland](https://fcitx-im.org/wiki/Using_Fcitx_5_on_Wayland).

- `~/.config/environment.d/99-fcitx5.conf`: `QT_IM_MODULES=wayland;fcitx` (**복수형 폴백**, Qt 6.8.2+).
  Qt 앱이 Wayland text-input 을 먼저 쓰고(=maliit·launcher 통합, 무지연), 미지원 앱만 fcitx 로 폴백.
  단수 `QT_IM_MODULE=fcitx` 를 쓰면 maliit 가 깨지므로 **금지**.
- `~/.config/gtk-3.0/4.0/settings.ini`: `gtk-im-module=fcitx` (GTK 앱·Ghostty 등).
- `XMODIFIERS=@im=fcitx` (XWayland 앱).
- fcitx5 는 KWin 의 **Virtual Keyboard 로 실행**(`fcitx5-wayland-launcher.desktop`). 독립 fcitx5
  autostart 는 충돌하므로 **비활성화**(mask + XDG Hidden). fcitx5 트레이의 "Restart" 는 누르지 말 것.

## 문제 해결

### 스크립트가 작동하지 않는 경우

1. **의존성 확인**:
   ```bash
   which kwriteconfig6 qdbus busctl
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

### 입력기(한글) 전환이 깨졌을 때

전환이 안 되거나 한글이 안 잡히면, launcher 기반 구조로 복구하는 헬퍼를 실행하세요:

```bash
./fix-fcitx5.sh
```

이 스크립트는 (launcher 기반 구조 기준):
- stale fcitx5 / maliit / launcher 프로세스 정리
- 독립 fcitx5 autostart **비활성화**(mask + Hidden) — KWin launcher 와의 충돌 제거
- 입력기 env 재작성(`QT_IM_MODULES=wayland;fcitx`, `gtk-im-module=fcitx`)
- `Wayland/InputMethod` 를 `fcitx5-wayland-launcher.desktop` 로, **VirtualKeyboard enabled 유지**
- keyboard-monitor 재시작

실행 후:
1. **env/gtk 변경은 재로그인 후 적용**(KWin 부분은 즉시).
2. 텍스트 입력칸 포커스 → **SHIFT+SPACE**(또는 한/영) 로 한글 전환 테스트.
3. fcitx5 트레이의 **"Restart" 는 누르지 말 것**(KWin 이 launcher 를 소유).

> 참고: 디버깅 과정에서 한때 `QT_IM_MODULE=fcitx`(단수) + 독립 fcitx5 autostart 로
> 우회했었는데, 이는 maliit 의 Wayland 경로와 충돌해 **타이핑 ~10초 지연**을 유발했습니다.
> 현재 구조(복수형 `QT_IM_MODULES` 폴백 + launcher)가 한글·maliit 를 모두 만족시킵니다.

이 스크립트는 언제든지 안전하게 다시 실행할 수 있습니다.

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
- **확인 환경**: Surface Pro 10, Manjaro(Arch) Linux, KDE Plasma 6 Wayland, fcitx5 + maliit
