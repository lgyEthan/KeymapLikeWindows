<h1 align="center">Keymap Like Windows</h1>

<p align="center">
  <strong>Mac에서 익숙한 키 배치와 Home / End 줄 이동</strong><br>
  자주 쓰는 키 배치 두 개를 저장하고 게임용 설정으로 전환할 수 있습니다.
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

## 빠른 시작

1. 최신 릴리스의 **Assets**에서 DMG를 받아 엽니다. [최신 릴리스](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)
2. **Keymap Like Windows**를 **응용 프로그램(Applications)** 폴더에 복사하고 디스크 이미지를 꺼냅니다.
3. 앱을 열고 **A**를 눌러 기본 배치 **Preset-GL**을 적용합니다. Spotlight나 Alfred에서 앱 이름으로 검색할 수도 있습니다.

## 키 배치 고르기

**A**와 **B**에 Control, Option, Command 배치를 저장해 두고 슬롯을 눌러 전환합니다. **B**는 처음에 비어 있습니다.

1. 빈 슬롯의 **+** 또는 설정된 슬롯의 **연필**을 누릅니다.
2. 여섯 카드 중 하나를 고릅니다. 위쪽은 물리 키, 아래쪽은 macOS에 전달되는 키입니다. **PC / Mac**은 키캡 미리보기의 이름과 순서를 전환합니다.
3. **Use in A** 또는 **Use in B**를 누르면 배치가 저장되고 즉시 적용됩니다.

<p align="center">
  <img src="docs/Layout-picker.png" width="480" alt="물리 키와 macOS 출력을 보여주는 여섯 키 배치 카드. Preset-GL 카드가 파란색으로 강조되어 있습니다.">
</p>

모델마다 배치가 다른 키보드를 쓴다면 **Settings → Preferences → Keyboard-specific overrides**에서 Control, Option, Command, Home, End를 따로 지정할 수 있습니다.

## 줄 이동과 입력 확인

- **Home / End to line edges**를 켜면 현재 줄의 시작과 끝으로 이동합니다. **Shift**와 함께 누르면 해당 위치까지 선택합니다.
- **Allow Accessibility…**가 표시되면 macOS **손쉬운 사용**에서 앱을 허용합니다. 실시간 줄 이동은 Finder 이름 수정, Slack 작성창, Notion 편집 영역 등에서 사용할 수 있습니다.
- **Test Keys…**를 열면 전달된 키 조합, 커서 위치, 연결된 키보드의 최종 매핑을 확인할 수 있습니다.

## Game 모드는 왜 쓰나요?

**Game**은 Mac에서 리그 오브 레전드를 할 때 겪은 두 문제에서 출발했습니다. Wi-Fi 핑이 주기적으로 튀었고, iPhone이나 iPad에서 영상을 틀면 AirPods가 그쪽으로 넘어가 Mac의 게임 소리가 끊기곤 했습니다.

### Wi-Fi 핑이 주기적으로 튈 때

당시 LoL Mode 테스트에서는 AirDrop 수신을 꺼도 핑이 계속 튀었습니다. **Disable AWDL**은 AirDrop 등 주변 기기 간 Wi-Fi 통신에 쓰이는 Apple Wireless Direct Link를 잠시 끕니다. [Apple의 기기 간 Wi-Fi 지연 설명](https://developer.apple.com/forums/thread/45210)

> 같은 Mac과 네트워크에서 공유기까지의 왕복 지연 p95는 AWDL을 켰을 때 **70.6 ms**, 껐을 때 **6.8 ms**, 다시 켰을 때 **77.9 ms**였습니다. p95는 응답의 95%가 그 시간 안에 도착했다는 뜻입니다.

AWDL을 끄면 AirDrop과 연속성 기능에 영향을 줄 수 있습니다. macOS가 AWDL을 끄거나 복원할 때 관리자 승인을 요청할 수 있습니다.

### 게임 중 AirPods가 다른 기기로 넘어갈 때

**Keep selected AirPods output active**는 Mac의 출력으로 선택된 AirPods에 무음을 재생해 게임 소리가 계속 들리도록 돕습니다. iPhone이나 iPad의 AirPods 설정에서도 자동 전환을 조정할 수 있습니다. [Apple의 AirPods 전환 안내](https://support.apple.com/ko-kr/104988)

### Game 모드 사용법

게임 전에 **Game**을 누릅니다. 앱이 적용한 키 재배치를 잠시 되돌리고, 지원되는 마우스의 가속과 핫 코너·AirDrop 수신을 끕니다. Magnet이 실행 중이면 종료합니다.

AWDL과 AirPods 옵션은 기본값이 꺼짐입니다. **Settings → Preferences → Game options**에서 켜거나 **Game**이 켜진 메인 창에서 조정할 수 있습니다.

게임이 끝나면 저장된 프리셋(**A** 또는 **B**)이나 **Return to original**을 누릅니다. Game이 바꾼 설정을 복원하고, 게임 전에 실행 중이던 Magnet을 다시 엽니다.

## 로그인 시 자동 적용

**Settings → Preferences → Reapply at login and keyboard reconnect**를 켜면 로그인과 키보드 재연결 시 선택한 배치를 다시 적용합니다. macOS가 요청하면 로그인 항목을 허용합니다.

## 복원과 제거

- **Return to original**은 이 앱을 적용하기 전 설정으로 돌아갑니다.
- **Settings → Mac Defaults**에서는 Mac의 키보드 사용자 지정을 검토하고 초기화할 수 있습니다. 초기화 전에 기존 값이 백업됩니다.
- 앱을 제거할 때는 **Settings → Preferences → Restore & Prepare to Remove…**를 실행한 뒤 앱을 휴지통으로 옮깁니다.

## Contributors

- **Codex** (OpenAI)
