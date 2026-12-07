<h1 align="center">Keymap Like Windows</h1>

<p align="center">
  <strong>Mac에서 Ctrl, Option, Command 키를 바꿔 쓰세요.</strong><br>
  키 배치 두 개를 저장해 번갈아 쓰고, Home과 End로 줄의 처음과 끝으로 이동할 수 있습니다. 게임할 땐 클릭 한 번으로 Game 모드를 켭니다.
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
  <a href="#빠른-시작">설치</a> · <a href="#키-배치-고르기">키 배치</a> · <a href="#줄-이동과-입력-확인">Home / End</a> · <a href="#game-모드는-왜-쓰나요">Game</a>
</p>

## 빠른 시작

1. 최신 릴리스의 **Assets**에서 DMG를 받아 엽니다. [최신 릴리스](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)
2. **Keymap Like Windows**를 **응용 프로그램(Applications)** 폴더로 옮긴 뒤 디스크 이미지를 꺼냅니다.
3. 응용 프로그램 폴더, Spotlight 또는 Alfred에서 앱을 엽니다. **A**를 눌러 **Preset-GL**을 적용하고 **Modifier keys verified**가 뜨는지 확인합니다.

## 키 배치 고르기

처음에는 **A**에 **Preset-GL**이 들어 있고 **B**는 비어 있습니다. 배치를 저장한 슬롯을 누르면 바로 그 배치로 바뀝니다.

1. 배치를 추가하려면 **+**, 저장된 배치를 바꾸려면 **연필**을 누릅니다.
2. **Preset-GL**을 고르면 화면에 표시된 내장·외장 키보드별 배치가 적용됩니다. 좌우에 같은 배치를 쓰려면 아래 여섯 가지 고정 배치 중 하나를 고릅니다. 각 카드의 위쪽은 실제로 누르는 키, 아래쪽은 Mac이 받는 키입니다. **PC / Mac**을 누르면 키캡 표시를 바꿀 수 있습니다.
3. **Use in A** 또는 **Use in B**를 누르면 저장한 배치로 바로 바뀝니다.

이전 버전에서는 일부 고정 배치도 **Preset-GL**로 표시됐습니다. 저장한 슬롯에 **Cycle via Cmd** 또는 **Ctrl ↔ Cmd**가 표시되면, **Preset-GL**을 선택해 키보드별 기본 배치를 사용할 수 있습니다.

<p align="center">
  <img src="docs/Layout-picker.png" width="480" alt="Preset-GL과 여섯 가지 고정 보조 키 배치를 보여주는 선택 화면.">
</p>

### 키보드를 여러 개 쓸 때

외장 키보드로 **Preset-GL**을 쓴다면 **Settings → Preferences → Preset-GL external keys**를 엽니다. 키보드에 적힌 순서에 맞춰 **Ctrl · Win · Alt** 또는 **Ctrl · Option · Cmd**를 고릅니다.

키보드 한 모델에서만 일부 키를 다르게 쓰려면 키보드를 연결한 뒤 **Settings → Preferences → Keyboard-specific overrides**를 엽니다. 슬롯과 모델을 골라 Control, Option, Command, Home, End를 바꿉니다. 그 모델에서 따로 지정한 키는 슬롯의 기본 배치보다 우선합니다.

PC 키보드와 Mac 배열 외장 키보드를 함께 쓴다면 같은 화면의 **Preset-GL key order**에서 모델별 배열을 고를 수 있습니다. 개별 키를 지정하면 그 키는 모델별 배열보다 우선합니다.

**Save**를 누른 뒤 슬롯을 다시 누르면 새 설정이 적용됩니다.

사용 중인 B 슬롯의 마지막 키 배치나 Home / End 설정을 지우면 Original로 돌아갑니다. Game에서 B로 복귀하도록 되어 있던 경우에도 B가 비면 Original로 돌아갑니다.

## 줄 이동과 입력 확인

1. **A** 또는 **B**를 고르고 **Home / End to line edges**를 켭니다. **Home**은 줄 처음으로, **End**는 줄 끝으로 이동합니다. **Shift**를 같이 누르면 그 위치까지 선택합니다.
2. Finder에서 파일 이름을 바꾸거나 Slack, Notion에서 쓸 때 **Enable Live…**가 보이면 누릅니다. macOS가 요청하면 **손쉬운 사용(Accessibility)** 또는 **입력 모니터링(Input Monitoring)**에서 Keymap Like Windows를 허용합니다. **Live Home / End active**가 뜨면 이미 열린 편집창에서 바로 써 보세요.
3. **Test Keys…**를 열고 예제 입력창에서 키를 눌러 봅니다. Mac이 받은 키 조합과 커서 위치, 키보드별 보조 키와 Home / End 배치를 볼 수 있습니다.

**Live Home / End**는 Finder, TextEdit, Slack, Notion의 텍스트 편집 영역에서 동작합니다. 터미널에는 macOS의 Home과 End 입력이 그대로 전달되며, 셸과 콘솔 편집기가 자체 키 설정으로 처리합니다.

키가 예상과 다르게 동작하면 **Settings → Details**에서 배치 적용 여부와 도우미 상태를 확인합니다.

### 터미널 명령줄에서 Fn+왼쪽·오른쪽 쓰기

1. 앱의 **Settings → Preferences → Terminal Home / End**에서 사용하는 셸을 선택하고 해당 셸의 **Install Home / End** 버튼을 누릅니다. zsh(`~/.zshrc`), Bash(`~/.inputrc`), fish(`~/.config/fish/config.fish`)를 각각 관리합니다. 실제 설정 파일의 경로가 화면에 표시된 경로와 다르면 **Choose Configuration File…**을 누릅니다. 이전 iTerm 전용 zsh 설정은 **Update zsh Home / End**로 업데이트합니다.
2. iTerm2나 표준 Home·End 신호를 보내는 터미널에서는 새 탭을 엽니다. macOS 기본 Terminal을 쓴다면 앱에서 **Open macOS Terminal Profile…**을 눌러 **Keymap Like Windows Home End** 프로필을 가져옵니다. 새 창에서 이 프로필을 선택하거나 **Terminal → Settings → Profiles**에서 기본값으로 지정합니다.
3. 셸 명령줄에 글자를 입력한 뒤 **Fn+←**, **Fn+→**를 누르면 줄 처음과 끝으로 이동합니다. 터미널은 표준 Home·End 신호를 전달합니다. Vim, 비밀번호 프롬프트, 앱에 전용 설정이 없는 셸은 이 키를 자체 설정으로 처리합니다.

앱은 기존 셸 설정 파일을 백업합니다. 앱에서 셸을 선택한 뒤 해당 셸의 **Remove Home / End** 버튼을 누르면 앱이 추가한 부분이 제거됩니다. 새 셸을 열면 변경이 반영됩니다.

## Game 모드는 왜 쓰나요?

Mac에서 리그 오브 레전드를 할 때 Wi-Fi 핑이 튀곤 했습니다. iPhone이나 iPad에서 영상을 틀면 AirPods가 그쪽으로 넘어가 게임 소리도 끊겼습니다. **Game** 모드는 이 두 문제를 겪으면서 생겼습니다.

### Wi-Fi 핑이 주기적으로 튈 때

LoL Mode를 테스트할 때는 AirDrop 수신을 꺼도 핑이 계속 튀었습니다. **Disable AWDL**을 켜면 AirDrop처럼 주변 기기와 Wi-Fi로 직접 연결할 때 쓰는 Apple Wireless Direct Link가 잠시 꺼집니다. [Apple의 기기 간 Wi-Fi 지연 설명](https://developer.apple.com/forums/thread/45210)

> AWDL을 끄니 공유기 핑이 **70.6 ms에서 6.8 ms**로 줄었습니다. 다시 켜자 **77.9 ms**로 뛰었습니다. *(응답 시간의 95th percentile)*

AWDL을 끄면 AirDrop과 연속성 기능에 영향이 있을 수 있습니다. 끄거나 다시 켤 때 macOS가 관리자 승인을 요청할 수 있습니다.

### 게임 중 AirPods가 다른 기기로 넘어갈 때

Mac의 사운드 출력을 AirPods로 선택하고 **Keep selected AirPods output active**를 켭니다. AirPods에 무음을 재생해 Mac과 연결이 유지되도록 돕습니다. iPhone이나 iPad의 AirPods 설정에서도 자동 전환을 바꿀 수 있습니다. [Apple의 AirPods 전환 안내](https://support.apple.com/ko-kr/104988)

### Game 모드 사용법

게임 전에 **Game**을 누릅니다. 앱에서 바꾼 키를 잠시 되돌리고, 지원되는 마우스에서는 가속을 끕니다. 핫 코너와 AirDrop 수신도 끄고, Magnet이 실행 중이면 종료합니다.

AWDL과 AirPods 옵션은 처음엔 꺼져 있습니다. **Game** 모드의 메인 창에서 바로 켜거나, **Settings → Preferences → Game options**에서 설정하고 **Save**를 누릅니다.

게임이 끝나면 배치를 저장해 둔 **A**나 **B**, 또는 **Return to original**을 누릅니다. Game이 바꾼 설정을 되돌리고, 게임 전에 실행 중이던 Magnet도 다시 엽니다.

#### Game 모드 단축키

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
