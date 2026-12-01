<h1 align="center">Keymap Like Windows</h1>

<p align="center">
  <strong>Mac에서 Ctrl, Option, Command 키를 원하는 배치로 쓰세요.</strong><br>
  키 배치 두 개를 저장하고 Home / End로 줄을 이동하거나, 클릭 한 번으로 Game 모드를 켤 수 있습니다.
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
2. **Keymap Like Windows**를 **응용 프로그램(Applications)** 폴더로 드래그한 뒤 디스크 이미지를 꺼냅니다.
3. 응용 프로그램 폴더, Spotlight, Alfred에서 설치된 앱을 엽니다. **A**를 눌러 **Preset-GL**을 적용합니다. **Modifier keys verified**가 표시되면 연결된 키보드에 배치가 적용된 상태입니다.

## 키 배치 고르기

**A**의 기본 배치는 **Preset-GL**이고 **B**는 처음에 비어 있습니다. 각 슬롯에 Control, Option, Command 배치를 저장한 뒤 슬롯을 눌러 전환합니다.

1. 빈 슬롯의 **+** 또는 설정된 슬롯의 **연필**을 누릅니다.
2. 여섯 배치 중 하나를 고릅니다. 위쪽은 실제 키보드에 적힌 키이고 아래쪽은 macOS에 전달되는 키입니다. **PC / Mac**으로 미리보기의 키캡을 바꿔 볼 수 있습니다.
3. **Use in A** 또는 **Use in B**를 누르면 배치가 저장되고 즉시 적용됩니다.

<p align="center">
  <img src="docs/Layout-picker.png" width="480" alt="물리 키와 macOS 출력을 보여주는 여섯 키 배치 카드. Preset-GL 카드가 파란색으로 강조되어 있습니다.">
</p>

### 키보드를 여러 개 쓸 때

기본 **Preset-GL**을 쓴다면 **Settings → Preferences → Preset-GL external keys**에서 외장 키보드에 적힌 순서를 고릅니다. **Ctrl · Win · Alt**와 **Ctrl · Option · Cmd** 중에서 선택할 수 있습니다.

특정 모델에만 다른 배치를 쓰려면 키보드를 연결한 뒤 **Settings → Preferences → Keyboard-specific overrides**를 엽니다. 슬롯과 키보드 모델을 고르고 Control, Option, Command, Home, End를 지정합니다. 지정한 키는 해당 모델에서 슬롯의 기본 배치보다 우선합니다.

위 설정을 바꾼 뒤에는 **Save**를 누르고 해당 슬롯을 다시 선택합니다.

## 줄 이동과 입력 확인

1. **A** 또는 **B**를 선택한 뒤 **Home / End to line edges**를 켭니다. **Home**과 **End**로 현재 줄의 시작과 끝으로 이동하고, **Shift**와 함께 누르면 그 위치까지 선택합니다.
2. Finder 이름 수정, Slack, Notion에서 쓰려면 **Live Home / End**를 사용합니다. **Enable Live…**가 보이면 누릅니다. 권한 요청이 뜨면 macOS의 **손쉬운 사용(Accessibility)** 또는 **입력 모니터링(Input Monitoring)**에서 Keymap Like Windows를 허용합니다. **Live Home / End active**가 표시되면 열려 있는 편집창에도 적용됩니다.
3. **Test Keys…**를 열고 예제 입력창에서 키를 눌러 봅니다. macOS에 실제로 전달된 키 조합, Home과 End를 눌렀을 때 커서가 이동한 위치, 연결된 키보드별 최종 배치를 확인할 수 있습니다.

현재 키 배치의 검증 결과와 키보드 도우미 상태는 **Settings → Details**에서 확인할 수 있습니다.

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

AWDL과 AirPods 옵션은 기본값이 꺼짐입니다. **Settings → Preferences → Game options**에서 켜고 **Save**를 누르거나, **Game**이 켜진 메인 창에서 조정할 수 있습니다.

게임이 끝나면 저장된 프리셋(**A** 또는 **B**)이나 **Return to original**을 누릅니다. Game이 바꾼 설정을 복원하고, 게임 전에 실행 중이던 Magnet을 다시 엽니다.

단축키로 Game 모드를 켜고 끄려면 **Settings → Preferences → Background helper**에서 **Physical Ctrl + Option + G shortcut**을 켜고 **Save**를 누릅니다. 관리자 승인이 필요한 AWDL 변경은 **Game** 버튼을 사용합니다.

## 로그인 시 자동 적용

키 배치를 적용한 뒤에는 메인 창을 닫아도 됩니다. Live Home / End는 키보드 도우미가 처리합니다.

로그인하거나 키보드를 다시 연결할 때 선택한 배치를 자동 적용하려면 **Settings → Preferences → Background helper**에서 **Reapply at login and keyboard reconnect**를 켜고 **Save**를 누릅니다. macOS가 요청하면 로그인 항목을 허용합니다.

## 복원과 제거

- **Return to original**은 이 앱에서 프리셋이나 Game을 적용하기 전의 설정을 복원합니다.
- **Settings → Mac Defaults**는 기존 macOS 키보드 사용자 지정을 초기화하는 기능입니다. **Scan Keyboard Settings** 또는 **Restore Original & Scan**을 눌러 현재 키 매핑, 저장된 보조 키 설정, 사용자 지정 키 바인딩을 확인합니다. **Reset Keyboard Defaults…**를 선택하면 수동 복원용 백업을 저장한 뒤 검토한 설정을 초기화합니다.
- 앱을 제거하려면 **Settings → Preferences → Restore & Prepare to Remove…**에서 복원을 마친 뒤 앱을 휴지통으로 옮깁니다.

## Contributors

- **Codex** (OpenAI)
