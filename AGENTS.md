# Kinesis KO 작업 지침

이 저장소는 macOS용 Kinesis KO의 독립적인 개발 단위다. 먼저 [개발 환경 설정](docs/development.md)과 [README](README.md)를 읽고 `git status -sb`로 기존 작업을 확인한다. 다른 저장소나 특정 Mac의 절대 경로에 의존하지 않는다.

## 변경 범위

- `Sources/KinesisCore`에 밴드 통신과 입력 판정 로직을 두고 `Tests/KinesisCoreTests`에서 모의 입력으로 검증한다. 다이얼을 변경하면 `PinchDial.swift`의 탭 구분과 신호 중단 시 해제를 확인한다.
- `Sources/Kinesis`에 SwiftUI 화면, 연결 상태와 Mac 동작을 두고 `Tests/KinesisTests`에서 검증한다. 화면 변경 시 공통 제목 높이와 여백을 유지하고 한국어와 영어에서 잘림을 확인한다.
- `Packaging/ko.lproj`와 `Packaging/en.lproj`의 문자열을 함께 점검한다. 한글 조합기 `Sources/Kinesis/Resources/hangul.js`는 앱에 포함된다. 필기 변경 시 [한글 사용법](docs/hangul.md)과 영어 필기 및 제스처 복귀 동작도 확인한다.
- 원본 프로젝트와의 관계, 서드파티 라이선스, Meta 제품 사진과 스크린샷 속 사진의 라이선스 예외를 유지한다. 사용법이 바뀌면 두 README를 갱신한다.

## 실기기와 개인정보

- 실행 중인 앱을 임의로 종료하거나 교체하지 않는다. 종료하면 미저장 학습 패턴이 사라진다. 사용자가 직접 저장한 패턴만 보관하고 센서 입력은 기록하지 않는다.
- 기존 앱 식별자, 키체인 항목, 등록 정보와 로컬 고정 서명을 유지한다. 등록 삭제, 소유자 변경, 초기화, 펌웨어 작업은 사용자가 명시적으로 요청한 범위에서만 한다.
- 실제 센서 데이터, 패턴, 키, 인증서 정보, 계정, 기기 식별자, 개인 경로를 코드·문서·테스트·로그·스크린샷에 넣지 않는다. 테스트에는 합성 데이터를 쓴다.

## 검증과 제출

1. 코드 변경 후 `swift test --no-parallel`을 실행한다. 배포 구성은 `./scripts/build.sh --stage-only`로 별도 빌드한다. 실기기에서만 확인할 수 있는 항목과 미실행 검사를 구분해 보고한다.
2. 문서만 변경했으면 링크와 명령을 확인한다. `git diff --check` 후 요청한 파일만 스테이징하고 `git diff --cached`로 공개될 내용 전체를 검토한다. `local/`, `dist/`, `.build/`를 강제로 추가하지 않는다.
3. 커밋과 푸시는 요청이 있을 때 진행한다. 푸시 대상은 `incago/kinesis-ko`의 `origin`이다. 원본 `upstream`은 비교용으로 둔다. 릴리즈 발행은 별도 요청이 있을 때만 한다.
