# CopyText

화면의 글자를 드래그해서 텍스트로 복사하는 macOS 메뉴바 앱입니다.
여러 줄에 걸친 문장은 한 줄로 이어 붙이고, 문단 사이와 목록 항목의 줄바꿈만 남깁니다.

- **⌘⇧Y** — 영역을 드래그하면 줄을 이어 붙여서 복사
- **⌥⌘⇧Y** — 화면의 줄바꿈 그대로 복사 (표, 목록, 코드)
- 복사되면 화면 위쪽에 결과가 잠깐 뜨고, 실패하면 이유를 빨간 알림으로 보여줍니다.
- 글자 인식은 macOS 내장 Vision으로 기기 안에서 처리합니다(한국어, 영어). 인터넷을 쓰지 않습니다.

## 설치

macOS 13 이상과 Command Line Tools가 필요합니다. Xcode는 없어도 됩니다.

```sh
xcode-select --install   # 이미 설치되어 있으면 건너뜀
git clone https://github.com/answndud/copy-text.git
cd copy-text
./make-cert.sh           # 처음 한 번: 서명용 인증서를 로그인 키체인에 만듦
./build.sh
```

`build.sh`가 앱을 빌드해서 `~/Applications/CopyText.app`에 설치하고 실행합니다.

`make-cert.sh`는 이 맥에서만 쓰는 자체 서명 인증서(`CopyText Local Signing`)를 만듭니다. 이 인증서로 서명하면 다시 빌드해도 macOS가 같은 앱으로 알아봐서 화면 기록 권한이 유지됩니다. 인증서 없이도 빌드는 되지만, 빌드할 때마다 권한을 다시 허용해야 합니다. 인증서를 지우려면 키체인 접근 앱에서 `CopyText Local Signing`을 삭제하세요.

## 처음 실행 후

1. 시스템 설정 → 개인정보 보호 및 보안 → **화면 및 시스템 오디오 녹음**에서 CopyText를 켭니다.
2. 메뉴바의 CopyText 아이콘 → **다시 시작**을 누릅니다. macOS는 앱을 다시 켜야 새 권한을 알아챕니다.

로그인할 때 자동으로 켜려면 메뉴의 **로그인 시 자동 실행**을 누릅니다.

### 권한을 켰는데도 권한 오류가 날 때

서명이 바뀌면(인증서 없이 빌드했거나, 인증서를 처음 만든 직후) macOS가 새 앱으로 봅니다. 설정에 CopyText가 켜져 있는데도 권한이 없다고 나오면, 목록에서 CopyText를 **−** 버튼으로 지우고 ⌘⇧Y를 다시 눌러 새로 허용한 뒤 **다시 시작**을 누르세요.

## 개발

```sh
swift run TextCoreCheck                       # 줄 이어 붙이기 규칙 테스트
.build/release/CopyText --ocr image.png       # 이미지 한 장의 인식 결과를 터미널에 출력
```

- `Sources/TextCore/LineJoiner.swift` — 줄 이어 붙이기 규칙
- `Sources/CopyText/` — 메뉴바 앱, 단축키, 화면 캡처(`screencapture -i`), 글자 인식
