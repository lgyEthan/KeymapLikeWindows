# Keymap Like Windows

Mac에서 **Control, Option, Command** 배치를 바꾸고, **Home / End**로 현재 줄의 시작과 끝으로 이동할 수 있는 앱입니다. 자주 쓰는 키 배치 두 개와 게임용 설정을 한 창에서 전환할 수 있습니다.

**[DMG 다운로드](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)** · macOS 13 Ventura 이상 · Apple Silicon 및 Intel

<img src="docs/App-preview.png" width="450" alt="Keymap Like Windows 메인 창. A 슬롯에는 Preset-GL, B 슬롯에는 배치 추가 버튼이 있으며 Game, Test Keys, Home / End를 사용할 수 있습니다.">

## 주요 기능

- **키 배치 A / B** — 여섯 가지 키캡 카드 중 하나를 각 슬롯에 저장합니다. 연결된 키보드 모델별로 Control, Option, Command, Home, End를 따로 지정할 수 있습니다.
- **Home / End 줄 이동** — Finder의 파일 이름 수정, Slack 작성창, Notion 편집 영역 등에서 현재 줄의 시작과 끝으로 이동합니다. Shift와 함께 누르면 범위를 선택합니다.
- **Test Keys** — 실제로 전달된 키 조합과 Home / End를 누른 뒤의 커서 위치를 확인합니다. 연결된 키보드의 최종 매핑도 볼 수 있습니다.
- **Game** — 지원되는 마우스의 가속을 끄고, 핫 코너와 AirDrop 수신을 일시적으로 중지합니다. AirPods 출력 유지와 AWDL 끄기는 선택 사항입니다. AWDL 변경에는 관리자 승인이 필요할 수 있으며 AirDrop과 연속성 기능에 영향을 줄 수 있습니다.

## 설치

1. [Releases](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)의 **Assets**에서 **KeymapLikeWindows** DMG를 내려받아 엽니다.
2. **Keymap Like Windows**를 **Applications(응용 프로그램)** 폴더에 복사하고 디스크 이미지를 꺼냅니다.
3. 응용 프로그램 폴더에서 앱을 엽니다. Spotlight나 Alfred에서 **Keymap Like Windows**를 검색해 열 수도 있습니다.

이 DMG는 Apple 공증을 받지 않았습니다. macOS가 첫 실행을 차단하면 [Apple의 앱 열기 안내](https://support.apple.com/ko-kr/102445)를 확인하세요.

## 키 배치 설정

1. **A**를 누르면 기본 **Preset-GL** 배치가 적용됩니다. **B**는 처음에 비어 있습니다.
2. 빈 슬롯의 **+** 또는 설정된 슬롯의 **연필**을 누릅니다. 카드 위쪽은 물리 키, 아래쪽은 macOS에 전달되는 키입니다. **PC / Mac**을 누르면 키캡의 이름과 순서를 바꿔서 볼 수 있습니다.
3. 원하는 카드를 고른 뒤 **Use in A** 또는 **Use in B**를 누르면 배치가 저장되고 바로 적용됩니다. 이후에는 슬롯을 누르면 전환됩니다.

<img src="docs/Layout-picker.png" width="500" alt="여섯 가지 키 배치를 비교하는 선택창. 각 카드에 물리 키와 macOS 출력이 짝으로 표시되며 Preset-GL이 파란색으로 강조됩니다.">

- **키보드별 설정**은 **Settings → Preferences → Keyboard-specific overrides**에서 지정합니다.
- **실시간 Home / End**는 메인 창의 **Home / End to line edges**를 켭니다. **Allow Accessibility…**가 표시되면 macOS 설정에서 앱에 손쉬운 사용 권한을 허용합니다. 업데이트 후에도 이 버튼이 표시되면 설치된 앱의 손쉬운 사용 허용을 껐다가 다시 켭니다.
- **로그인 및 키보드 재연결 시 자동 적용**을 원하면 **Settings → Preferences → Reapply at login and keyboard reconnect**를 켭니다.

## 복원과 제거

- **Return to original**은 앱이 적용하기 전 설정으로 돌아갑니다.
- **Settings → Mac Defaults**에서는 Mac의 키보드 사용자 지정을 검토하고 초기화할 수 있습니다. 초기화 전에 기존 값이 백업됩니다.
- 앱을 제거하려면 **Settings → Preferences → Restore & Prepare to Remove…**를 먼저 실행한 뒤 앱을 휴지통으로 옮깁니다.

## Contributors

- **Codex** (OpenAI)
