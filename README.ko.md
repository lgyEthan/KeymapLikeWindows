<h1 align="center">Keymap Like Windows</h1>

<p align="center">
  <strong>Mac에서도 Windows처럼 키보드를 쓰세요.</strong><br>
  Ctrl+C와 Ctrl+V로 복사·붙여넣기하고, 내장·외장 키보드의 보조 키를 바꾸거나 Home과 End로 줄의 처음과 끝으로 이동할 수 있습니다.
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>한국어</strong>
</p>

<p align="center">
  <a href="https://github.com/lgyEthan/KeymapLikeWindows/releases/latest"><strong>macOS용 다운로드</strong></a><br>
  macOS 13 이상 · Apple Silicon 및 Intel · Apple 공증
</p>

<p align="center">
  <img src="docs/App-preview.png" width="480" alt="Keymap Like Windows 메인 창. Preset-GL이 활성화된 A 슬롯, 빈 B 슬롯, Game, Test Keys, Home / End 스위치가 보입니다.">
</p>

<p align="center">
  <a href="#빠른-시작">설치</a> · <a href="#키-배치-고르기">키 배치</a> · <a href="#home과-end">Home / End</a> · <a href="#터미널-명령줄에서-fn왼쪽오른쪽-쓰기">터미널</a> · <a href="#game-모드">Game</a>
</p>

## 빠른 시작

1. 최신 릴리스의 **Assets**에서 `.dmg`를 받아 엽니다. [최신 릴리스](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)
2. **Keymap Like Windows**를 **응용 프로그램(Applications)** 폴더로 옮기고 거기서 앱을 엽니다.
3. **A**를 눌러 **Preset-GL**을 적용합니다. 이제 Mac 앱에서도 물리 Ctrl 키를 눌러 Ctrl+C와 Ctrl+V를 쓸 수 있습니다.

## 키 배치 고르기

**A**에는 **Preset-GL**이 들어 있습니다. **B**에 다른 배치를 저장해 두고 슬롯을 눌러 전환할 수 있습니다.

1. 배치를 추가하려면 **+**, 저장된 배치를 바꾸려면 **연필**을 누릅니다.
2. **Preset-GL**을 고르면 화면에 표시된 내장·외장 키보드별 배치가 적용됩니다. 좌우에 같은 배치를 쓰려면 아래 여섯 가지 고정 배치 중 하나를 고릅니다. 각 카드의 위쪽은 실제로 누르는 키, 아래쪽은 Mac이 받는 키입니다. **PC / Mac**을 누르면 키캡 표시를 바꿀 수 있습니다.
3. **Use in A** 또는 **Use in B**를 누르면 저장한 배치로 바로 바뀝니다.

<p align="center">
  <img src="docs/Layout-picker.png" width="480" alt="Preset-GL과 여섯 가지 고정 보조 키 배치를 보여주는 선택 화면.">
</p>

### 키보드를 여러 개 쓸 때

외장 키보드로 **Preset-GL**을 쓴다면 **Settings → Preferences → Preset-GL external keys**를 엽니다. 키보드에 적힌 순서에 맞춰 **Ctrl · Win · Alt** 또는 **Ctrl · Option · Cmd**를 고릅니다.

키보드 한 모델에서만 일부 키를 다르게 쓰려면 키보드를 연결한 뒤 **Settings → Preferences → Keyboard-specific overrides**를 엽니다. 슬롯과 모델을 골라 Control, Option, Command, Home, End를 바꿉니다. 그 모델에서 따로 지정한 키는 슬롯의 기본 배치보다 우선합니다.

PC 키보드와 Mac 배열 외장 키보드를 함께 쓴다면 같은 화면의 **Preset-GL key order**에서 모델별 배열을 고를 수 있습니다. 개별 키를 지정하면 그 키는 모델별 배열보다 우선합니다.

**Save**를 누른 뒤 슬롯을 다시 누르면 새 설정이 적용됩니다.

## Home과 End

1. **A** 또는 **B**를 고르고 **Home / End to line edges**를 켭니다. **Home**은 줄 처음으로, **End**는 줄 끝으로 이동합니다. **Shift**를 같이 누르면 그 위치까지 선택합니다.
2. Finder, TextEdit, Slack, Notion의 편집 영역에서는 **Live Home / End**를 씁니다. **Enable Live…**가 보이면 누르고, macOS가 요청하면 **손쉬운 사용** 또는 **입력 모니터링**을 허용합니다.

**Test Keys…**를 열면 누른 키를 Mac이 어떻게 받는지 볼 수 있습니다. **Settings → Details**에서는 적용된 키 배치와 도우미 상태를 확인할 수 있습니다.

### 터미널 명령줄에서 Fn+왼쪽·오른쪽 쓰기

1. **Settings → Preferences → Terminal Home / End**에서 **zsh**, **Bash**, **fish** 중 쓰는 셸을 고르고 해당 셸의 **Install Home / End** 버튼을 누릅니다. 별도 설정 파일을 쓰는 경우 **Choose Configuration File…**에서 지정합니다.
2. iTerm2나 표준 Home·End 신호를 보내는 터미널에서는 새 탭을 엽니다. macOS 기본 Terminal을 쓴다면 앱에서 **Open macOS Terminal Profile…**을 눌러 **Keymap Like Windows Home End** 프로필을 가져옵니다. 새 창에서 이 프로필을 선택하거나 **Terminal → Settings → Profiles**에서 기본값으로 지정합니다.
3. 셸 명령줄에 글자를 입력한 뒤 **Fn+←**, **Fn+→**를 누르면 줄 처음과 끝으로 이동합니다. 터미널은 표준 Home·End 신호를 전달합니다. Vim, 비밀번호 프롬프트, 앱에 전용 설정이 없는 셸은 이 키를 자체 설정으로 처리합니다.

앱은 기존 셸 설정 파일을 백업합니다. 앱에서 셸을 선택한 뒤 해당 셸의 **Remove Home / End** 버튼을 누르면 앱이 추가한 부분이 제거됩니다. 새 셸을 열면 변경이 반영됩니다.

## Game 모드

게임 전에 **Game**을 누릅니다. 앱에서 바꾼 키를 잠시 되돌리고, 지원되는 마우스에서는 가속을 끕니다. 핫 코너와 AirDrop 수신도 끄고, Magnet이 실행 중이면 종료합니다.

**Keep selected AirPods output active**는 선택한 AirPods가 Mac에 연결된 상태를 유지하도록 돕습니다. **Disable AWDL**은 AirDrop과 일부 연속성 기능에 쓰이는 기기 간 Wi-Fi를 잠시 끕니다. macOS가 관리자 승인을 요청할 수 있습니다. 두 옵션은 Game 창이나 **Settings → Preferences → Game options**에서 켤 수 있습니다.

게임이 끝나면 배치를 저장해 둔 **A**나 **B**, 또는 **Return to original**을 누릅니다. Game이 바꾼 설정을 되돌리고, 게임 전에 실행 중이던 Magnet도 다시 엽니다.

### Game 모드 단축키

**Settings → Preferences → Background helper**에서 **Physical Ctrl + Option + G shortcut**을 켜고 **Save**를 누릅니다. 아래 표는 키보드 왼쪽 보조 키에 적힌 이름을 기준으로 합니다.

| 키보드 | 초기 Preset-GL을 쓸 때 | Game에서 기본 키 배치로 돌아왔을 때 |
| --- | --- | --- |
| Mac 키보드 | **Ctrl + Option + G** | **Ctrl + Option + G** |
| Ctrl · Win · Alt로 설정한 PC 키보드 | **Ctrl + Win + G** | **Ctrl + Alt + G** |

초기 Preset-GL에서 PC 키보드 오른쪽 보조 키로 누를 때는 **오른쪽 Ctrl + 오른쪽 Alt + G**를 씁니다. 여섯 고정 배치 중 하나를 골랐다면 Mac 키보드에서는 **Ctrl + Option + G**, PC 키보드에서는 **Ctrl + Alt + G**를 누릅니다. 앱은 이 키들이 macOS에 보내는 조합을 단축키로 등록합니다. 연결된 키보드마다 등록할 조합이 다르면 앱에서 모드를 바꿉니다. 단축키 상태는 **Settings → Details**에서 확인할 수 있습니다.

**Disable AWDL**을 쓰는 경우에는 앱에서 모드를 바꿔 관리자 승인을 진행합니다.

## 키보드 재연결과 로그인 시 자동 적용

배치를 적용하고 나면 앱 창을 닫아도 됩니다. 현재 로그인 세션에서는 새 키보드를 연결하면 도우미가 활성 프리셋을 적용합니다. Live Home / End를 켜 둔 경우 이 기능도 계속 쓸 수 있습니다.

로그인할 때 도우미를 자동으로 시작하려면 **Settings → Preferences → Background helper**에서 **Reapply at login**을 켜고 **Save**를 누릅니다. macOS가 요청하면 로그인 항목을 허용합니다.

## 복원과 제거

- **Return to original**을 누르면 이 앱에서 프리셋이나 Game을 켜기 전에 쓰던 설정으로 돌아갑니다.
- Mac의 키보드 설정을 초기화하려면 **Settings → Mac Defaults**를 엽니다. **Scan Keyboard Settings** 또는 **Restore Original & Scan**을 누르면 지워질 키 매핑, 보조 키 설정, 사용자 지정 키 바인딩을 미리 볼 수 있습니다. **Reset Keyboard Defaults…**를 누르면 해당 설정을 백업한 뒤 지웁니다. 필요하면 백업을 수동으로 복원할 수 있습니다.
- 앱을 지우려면 **Settings → Preferences → Restore & Prepare to Remove…**를 엽니다. 복원이 끝나면 앱을 휴지통으로 옮깁니다.

## Contributors

- **Codex** (OpenAI)
