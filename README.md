<picture>
  <source media="(prefers-color-scheme: dark)" srcset="design/kinesis-links-dark.svg">
  <img src="design/kinesis-links.svg" width="64" alt="">
</picture>

# Kinesis KO

Meta Neural Band로 Mac을 제어하고, 책상 위에 손가락으로 쓴 한글을 자모 단위로 연습하는 macOS 앱입니다.

**[최신 버전 다운로드](https://github.com/incago/kinesis-ko/releases/latest)** · [English](README.en.md) · [한글 필기 가이드](docs/hangul.md) · [원본 Kinesis](https://github.com/callbacked/kinesis)

## 원본과의 관계

Kinesis KO는 [callbacked/kinesis](https://github.com/callbacked/kinesis)의 **비공식 커뮤니티 포크**입니다. [원본 0.5.0의 기준 커밋](https://github.com/callbacked/kinesis/commit/5c78485f48c0758e2ce46ee11d3aaa070d827b75)에서 출발했습니다. 원작자와 Meta가 이 포크를 배포하거나 지원하지 않습니다. 원본의 공헌과 커밋 이력은 그대로 유지합니다.

| 영역 | 원본에서 이어받은 기능 | 이 포크에서 추가하거나 바꾼 부분 |
| --- | --- | --- |
| Mac 제어 | 스와이프, 탭, 회전 제스처와 단축키 매핑 | 연결 시 활성 모드 요청, 식별자 변경 시 기존 등록 키로 재연결 |
| 필기 | 밴드의 필기 모델을 활용한 실험적 영어 입력 | 기기별 모델 검색, 한글 문장 학습, 자모 후보 비교 및 조합 |
| 화면 | SwiftUI 앱, 메뉴 막대와 손 모형 | 한국어와 영어 전환, 사이드바, 창 크기 및 제목 정렬 |
| 기기 관리 | Bluetooth 연결과 Meta 로그인 | 키체인 백업, 모델 진단, 펌웨어 상태 확인 및 실험적인 전송 도구 |

## 설치와 첫 연결

macOS 14 이상에서 Apple Silicon과 Intel Mac을 지원합니다. 실제 제스처와 필기에는 Meta Neural Band가 필요합니다.

1. [Releases](https://github.com/incago/kinesis-ko/releases/latest)에서 **Kinesis-KO**로 시작하는 macOS ZIP을 받아 압축을 풉니다. 기존 앱에서 보관할 패턴을 저장하고 앱을 완전히 종료한 뒤 `Kinesis.app`을 응용 프로그램 폴더에 복사합니다.
2. 공개 ZIP은 임시 서명(ad hoc)이며 Apple 공증을 받지 않았습니다. macOS에서 실행을 제한할 수 있습니다. 아래 소스 빌드 방법도 제공됩니다. [Apple의 앱 보안 안내](https://support.apple.com/ko-kr/guide/mac-help/mh40616/mac)
3. Bluetooth 접근을 허용합니다. 이 Mac에서 이미 등록했다면 **연결**을 먼저 사용합니다. 처음 등록할 때만 밴드 버튼을 약 3초 눌러 흰색이 빠르게 깜빡이면 떼고, 페어링과 Meta 로그인 안내를 따릅니다.
4. 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 Kinesis를 허용하고 **Mac 제어 켜기**를 누릅니다. **밴드 → 실행 시 자동 연결**을 켜면 다음 실행 때 연결을 시도합니다.

> **기존 사용자** · 원본과 앱 식별자, 설정, 키체인 항목 이름을 공유합니다. 두 앱을 동시에 실행하지 마세요. 서명이 바뀌면 키체인과 손쉬운 사용 권한을 다시 요청할 수 있습니다. 다른 Mac으로 키가 자동 이전되지는 않습니다. 새 소유자로 등록하면 이전 기기 연결에 영향을 줄 수 있습니다. 재연결을 위해 기존 등록을 삭제하거나 초기화하지 마세요.

## 한글 필기를 시작하려면

**밴드 → 개발자 모드**를 켠 뒤 **필기 → 한글**로 이동합니다. 손글씨 입력을 켜고 **문장 학습**에서 ‘나도 가’를 선택해 보세요. ‘나’, ‘도’, ‘가’를 한 글자씩 쓰고 글자 사이에 약 1초씩 쉽니다. 결과를 검토한 뒤 사용할 패턴을 적용합니다.

**자모 입력**에서 한 자모씩 쓰고 후보를 고르면 앱 안에서 음절로 조합됩니다. 결과는 **복사**로 가져갈 수 있습니다. 문장 학습은 개인 자모 패턴을 만드는 실험이며, 자유롭게 쓴 한글 문장 전체를 자동으로 받아쓰는 기능은 지원하지 않습니다. [예제와 문제 해결](docs/hangul.md)

## 데이터와 실험 기능

- 일반 배포 빌드는 실시간 센서 신호를 파일로 기록하지 않습니다. **저장**을 누른 개인 패턴만 JSON으로 보관합니다. 세션과 등록 키는 macOS 키체인에 보관합니다. 로그인과 기기 등록에는 Meta와의 통신이 필요합니다.
- 앱의 개발자 모드와 소스의 개발용 빌드는 다릅니다. 디버그 또는 `--dev` 빌드에는 센서 기록 도구가 포함됩니다. 개인 패턴, 로그인 정보, 키, 진단 기록을 이슈에 첨부하지 마세요.
- 필기 지원은 펌웨어와 사용 가능한 모델에 따라 달라집니다. 펌웨어 조회 시 기기 식별 정보와 버전이 Meta로 전송됩니다. 앱 자체의 펌웨어 설치는 실기기에서 끝까지 검증되지 않았습니다. 일반 사용에는 공식 업데이트 경로를 권장합니다.

## 소스 빌드

Xcode와 Swift 6 도구가 필요합니다. 연결된 앱을 종료하고 실행하세요.

```sh
git clone https://github.com/incago/kinesis-ko.git
cd kinesis-ko
swift test --no-parallel
./scripts/build.sh
open dist/Kinesis.app
```

## 출처와 라이선스

- [Kinesis](https://github.com/callbacked/kinesis)와 [Kinesis V2](https://github.com/weisser-dev/kinesis-v2) 기여자에게 감사드립니다. V2의 활성 모드 요청과 모델 탐색 방식을 참고했습니다. [MIT 라이선스](LICENSE)
- 펌웨어 통신은 [896kb/band-core](https://gitlab.com/896kb/band-core)를 참고했습니다. [라이선스](Packaging/LICENSE-band-core)
- 손 모형에는 [Amazon의 MIT 라이선스](Sources/Kinesis/Resources/Hand-LICENSE.txt)가 적용됩니다. 이 포크의 밴드 그림은 SwiftUI 도형으로 그립니다.
