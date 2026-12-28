# PadDeck

<img src="docs/icon.png" width="128" alt="PadDeck 아이콘">

오른쪽 ⌘를 누르고 있는 동안 트랙패드를 컨트롤 패드로 바꾸는 개인용 macOS 메뉴 막대 앱입니다. (macOS 14 이상, 내장 트랙패드)

| 위치 | 기본 동작 |
|---|---|
| 왼쪽 / 오른쪽 가장자리 | 위아래로 밀어 밝기 / 음량 |
| 위쪽 | 버튼: 이전, 재생, 다음 (손을 뗄 때 실행, 벗어나면 취소) |
| 가운데 | 한 획으로 그리기: 원 = Mission Control, 체크 = ⌘S, Z = ⌘Z |

두 손가락 이상은 평소처럼 동작합니다. 오른쪽 ⌘+C 같은 단축키도 그대로 되며, 이때 ⌘를 놓을 때까지 패드는 꺼집니다.

## 알아둘 점

- Apple이 공개하지 않은 기능(`MultitouchSupport`, `DisplayServices`)을 씁니다. macOS 업데이트로 작동하지 않을 수 있습니다.
- 손쉬운 사용 권한이 필요합니다. 누르고 있는 동안 포인터를 고정하고 단축키를 대신 보내기 위해서입니다.
- Magic Trackpad는 지원하지 않습니다.

## 설치

1. [**Releases**](https://github.com/KangBokyeong/PadDeck/releases/latest)에서 `PadDeck-1.0.zip`을 내려받아 두 번 클릭해 압축을 풉니다.
2. **PadDeck**을 **응용 프로그램** 폴더로 옮깁니다.
3. 앱을 엽니다. Apple의 **공증을 받지 않은 앱**이라 확인할 수 없다는 경고가 나옵니다(공증에는 유료 개발자 등록이 필요합니다). 휴지통으로 옮기지 말고 경고를 닫습니다.
4. **시스템 설정 > 개인정보 보호 및 보안**에서 아래의 **보안** 항목으로 내려가 PadDeck 옆의 **그래도 열기**를 누르고, 로그인 암호로 확인합니다.
5. 앱이 요청하는 [손쉬운 사용 권한](#손쉬운-사용-권한)을 켭니다.

새 버전으로 바꾸면 권한을 다시 켜야 할 수 있습니다. 목록에 PadDeck이 켜져 있는데도 작동하지 않으면 목록에서 지운 뒤 다시 추가하세요.

파일을 받은 곳을 믿을 수 있을 때만 여세요. 이곳에 올린 파일이 맞는지 확인하려면 아래 명령의 결과를 릴리스 페이지의 체크섬과 비교하세요.

```sh
shasum -a 256 ~/Downloads/PadDeck-1.0.zip
```

## 직접 빌드

Xcode가 필요합니다. 배포용 zip은 `./scripts/release.sh`로 만듭니다.

```sh
./scripts/build.sh
open PadDeck.app
```

터치 입력만 확인하려면(권한 불필요, 5초 동안 좌표를 터미널에 출력):

```sh
./PadDeck.app/Contents/MacOS/PadDeck --probe 5
```

## 손쉬운 사용 권한

처음 실행하면 권한 요청이 뜹니다. **시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용**에서 PadDeck을 켜세요. 켜면 다시 실행하지 않아도 몇 초 안에 적용됩니다. 문제가 있으면 메뉴 막대 아이콘이 경고 모양으로 바뀌고, 메뉴에 이유가 나옵니다.

## 설정

[examples/config.json](examples/config.json)은 `fn` 키, 복사·붙여넣기·캡처 버튼, L을 그리면 화면 잠금을 쓰는 예시입니다. 아래 설정 파일 위치에 복사해 쓸 수 있습니다.

메뉴의 **설정 파일 열기** 또는 `~/Library/Application Support/PadDeck/config.json`. 저장하면 1초쯤 뒤 적용됩니다. 오류가 있으면 이전 설정을 유지하고 메뉴에 위치와 이유를 표시합니다. 생략한 최상위 항목은 기본값을 씁니다.

| 항목 | 값 |
|---|---|
| `activationKeys` | `rightCommand`, `rightOption`, `rightControl`, `rightShift`, `fn`, `leftControl`, `leftOption` 중 하나 이상. 여러 개면 아무거나 눌러도 켜짐 |
| `zones` | `sideWidth` 0.05~0.4, `topHeight` 0.05~0.5 (트랙패드 대비 비율) |
| `hud`, `haptics` | `true` / `false` |
| `shapeThreshold` | 0.5~0.99. 높을수록 엄격 |
| `left`, `right` | `type`: `volume`, `brightness`, `scroll`, `none` / `sensitivity`: 0.1~5 |
| `buttons` | 1~8개. `label`, `action` |
| `fourFingerTap` | 네 손가락으로 톡 칠 때의 동작. 활성 키 없이 작동. 생략하면 끔 |
| `shapes` | `name`, `action`, 직접 만든 도형은 `points` |

`none`인 가장자리는 가운데 영역이 됩니다.

### 동작(`action`)

```json
{ "type": "media", "command": "playPause" }
{ "type": "shortcut", "keys": "cmd+shift+4" }
{ "type": "open", "target": "/System/Applications/Calculator.app" }
{ "type": "open", "target": "https://example.com" }
{ "type": "shell", "command": "say 안녕" }
{ "type": "missionControl" }
```

- `media`: `playPause`, `next`, `previous`, `mute`
- `shortcut`: `cmd`, `shift`, `opt`, `ctrl` + 키 하나. 문자·숫자·기호, `f1`~`f12`, `left` `right` `up` `down`, `return` `tab` `space` `delete` `forwarddelete` `esc` `home` `end` `pageup` `pagedown`. 문자는 영문 자판 위치 기준입니다.
- `open`: `/` 또는 `~/`로 시작하는 경로, 또는 URL
- `shell`: 적은 명령을 `/bin/zsh -c`로 그대로 실행합니다. 믿을 수 있는 명령만 적으세요.

### 직접 만드는 도형

내장 도형은 `circle`, `check`, `z`입니다. 다른 도형은 그리는 순서대로 꺾이는 점을 적습니다. 좌표는 트랙패드 전체를 0~1로 본 `[x, y]`이고 **왼쪽 아래가 `[0, 0]`** 입니다.

```json
{ "name": "L", "points": [[0.3, 0.8], [0.3, 0.2], [0.6, 0.2]],
  "action": { "type": "open", "target": "~/Downloads" } }
```

- 트랙패드는 가로가 더 길어서, 같은 숫자라도 가로가 약 1.6배 깁니다.
- 열린 도형은 적은 방향으로 그려야 합니다. 시작과 끝이 만나는 도형은 어느 점, 어느 방향에서 시작해도 됩니다.
- 직선은 쓸 수 없습니다. 서로 비슷한 도형은 구별하지 못해 둘 다 실행되지 않습니다. 예: 사각형은 원과 비슷합니다.

## 종료와 삭제

메뉴에서 **종료**를 누릅니다. 삭제하려면 종료한 뒤 `PadDeck.app`과 `~/Library/Application Support/PadDeck` 폴더를 지우고, 손쉬운 사용 목록에서 PadDeck을 제거하세요.

터치와 키 입력을 저장하지 않으며, 네트워크 코드가 없습니다.
