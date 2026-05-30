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
sudo pacman -S kde-cli-tools qt5-tools maliit-framework

# Ubuntu/Debian
sudo apt install kde-cli-tools qttools5-dev-tools maliit-framework

# Fedora
sudo dnf install kde-cli-tools qt5-qttools maliit
```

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

## 작동 원리

1. `/proc/bus/input/devices`에서 키보드 타입 입력 장치 검색
2. Surface Pro Type Cover나 외부 키보드 감지
3. 키보드 상태에 따른 KDE 설정 변경:
   - `kwriteconfig5`로 VirtualKeyboard 설정 수정
   - 해당 입력기 프로세스 시작/중지
   - `qdbus`로 KWin 설정 재적용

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