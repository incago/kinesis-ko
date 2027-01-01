# 새 Mac에서 Kinesis KO 개발하기

macOS 14 이상과 Swift 6을 지원하는 Xcode가 필요합니다. Apple Silicon과 Intel을 지원합니다. **소스 빌드와 기본 테스트에는 밴드, Meta 로그인, 개인 서명 인증서가 필요 없습니다.** 기존 Mac에서 가져올 파일 없이 시작할 수 있습니다.

## 1. 도구와 소스 확인

Xcode를 설치하고 한 번 열어 초기 설정을 마칩니다. 터미널에서 작업할 상위 폴더로 이동한 뒤 실행합니다.

```sh
xcode-select -p
xcodebuild -version
swift --version
git clone https://github.com/incago/kinesis-ko.git
cd kinesis-ko
git status -sb
swift package describe
```

`xcodebuild`가 Command Line Tools만 가리킨다고 나오면 Xcode 설정의 Locations → Command Line Tools에서 설치한 Xcode를 선택하고 다시 확인합니다. 소스 편집은 `open Package.swift`로 시작할 수 있습니다. 아래 명령은 저장소 루트에서 실행합니다.

## 2. 밴드 없이 먼저 검증

기존 실험용 환경 변수가 없는 새 터미널에서 실행합니다. 테스트는 디버그 구성으로, 앱은 일반 배포 구성으로 빌드합니다.

```sh
swift test --no-parallel
KINESIS_PUBLIC_BUILD=1 ./scripts/build.sh --stage-only
codesign --verify --deep --strict dist/preview/Kinesis.app
lipo -archs dist/preview/Kinesis.app/Contents/MacOS/Kinesis
```

테스트 실패가 없고 마지막 출력에 `arm64`와 `x86_64`가 모두 보이면 기본 검증을 마친 것입니다. 위 공개 빌드 명령은 `dist/preview/Kinesis.app`만 교체합니다. 빌드만 확인할 때는 앱을 실행할 필요가 없습니다.

`KINESIS_PUBLIC_BUILD=1`은 해당 명령에서만 임시 서명(ad hoc)을 선택하고 실행 파일의 로컬 디버그 경로를 검사합니다. Apple 공증은 포함되지 않습니다. 평소 개발용 셸에 이 변수를 상시 설정하면 고정 서명을 건너뜁니다.

### 권한 설정에서 빌드 구분하기

| 빌드 명령 | 선택할 앱 | 센서 기록 도구 |
| --- | --- | --- |
| `./scripts/build.sh` | `dist/Kinesis.app` | 없음 |
| `./scripts/build.sh --stage-only` | `dist/preview/Kinesis Dev.app` | 없음 |
| `./scripts/build.sh --dev` | `dist/Kinesis Dev.app` | 포함 |
| `KINESIS_PUBLIC_BUILD=1 ./scripts/build.sh --stage-only` | `dist/preview/Kinesis.app` | 없음 |

위 표는 기존 빌드 환경 변수를 해제한 경우입니다. `KINESIS_DEV=1`은 `--dev`와 동일합니다. `--dev --stage-only`를 함께 사용하면 기록 도구가 포함된 앱이 `dist/preview/Kinesis Dev.app`에 만들어집니다.

로컬 미리보기에 손쉬운 사용 권한을 설정하려면 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 `+`를 누르고 `dist/preview/Kinesis Dev.app`을 고르세요. 릴리즈와 앱 식별자, 설정, 등록 키를 공유합니다. 이름만으로 권한이 분리되지는 않으므로 실행할 경로를 확인하세요.

## 3. 반복 실행을 위한 로컬 서명

같은 Mac에서 재빌드할 때 같은 인증서와 앱 경로를 사용하면 손쉬운 사용 권한을 다시 요청할 가능성을 줄일 수 있습니다. 이 설정은 Mac마다 따로 합니다.

1. Xcode의 계정 설정에서 이 Mac에서 사용할 Apple Development 인증서를 준비합니다.
2. 아래 명령으로 Git에서 제외되는 경로를 확인합니다. 마지막 명령의 출력에는 이름과 인증서 정보가 있으므로 이 Mac에서만 확인하세요.

```sh
mkdir -p local
git check-ignore -v local/signing-identity
security find-identity -v -p codesigning
```

3. `local/signing-identity`가 이미 있으면 덮어쓰지 마세요. 처음 설정할 때만 `nano local/signing-identity`로 파일을 열고 선택한 Apple Development 행의 **대문자 40자리 SHA-1 지문만** 한 줄에 넣습니다. 번호와 이름은 제외합니다. Control-O, Return, Control-X 순서로 저장하고 닫습니다.
4. 아래 명령이 성공하는지 확인합니다. 출력에 지문이 포함되므로 화면에 표시하지 않습니다.

```sh
test -s local/signing-identity && (
  unset KINESIS_PUBLIC_BUILD KINESIS_SIGNING_IDENTITY
  ./scripts/build.sh --check-signing >/dev/null && echo OK
)
```

기본 설정에서 고정 파일이 없으면 유효한 Apple Development 인증서가 하나일 때 자동 선택하고 그 외에는 임시 서명을 사용합니다. 고정한 인증서가 유효하지 않으면 빌드가 중단됩니다. 이때는 키체인의 인증서와 개인 키, 지문, 서명 환경 변수를 확인하세요. 밴드 등록은 그대로 두세요.

## 4. 앱 실행과 실기기 확인

기존 앱에서 보관할 패턴은 직접 저장하고 메뉴 막대에서 종료합니다. 창만 닫으면 앱이 실행 중일 수 있습니다. 일반 빌드와 개발용 빌드, 원본 Kinesis는 앱 식별자와 설정을 공유하므로 한 번에 하나만 실행하세요.

```sh
unset KINESIS_DEV KINESIS_PUBLIC_BUILD KINESIS_SIGNING_IDENTITY
./scripts/build.sh && open dist/Kinesis.app
```

- 새 Mac에 소스만 복제하면 밴드 등록과 키체인 키는 이전되지 않습니다. 기존 Mac의 연결을 유지해야 한다면 새 소유자 등록 전에 멈추세요. 이 Mac에 등록이 있으면 **연결**부터 시도합니다. 첫 등록은 [설치와 첫 연결](../README.md#설치와-첫-연결)을 따릅니다.
- Bluetooth 접근을 허용합니다. 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 실행한 `dist/Kinesis.app`을 허용하고 **Mac 제어 켜기**를 선택합니다. 다른 경로의 앱을 등록하지 않았는지 확인하세요.
- 밴드를 착용하고 제스처 인식 횟수 증가를 확인합니다. 지원 모델에서는 영어 필기와 [한글 필기](hangul.md)를 확인하고 필기를 종료한 뒤 제스처가 다시 동작하는지 봅니다. 자동 연결을 확인하려면 **밴드 → 실행 시 자동 연결**을 켜고 저장할 패턴을 확인한 뒤 종료·재실행합니다.
- 앱 설정의 개발자 모드와 빌드 옵션은 별개입니다. Xcode 기본 디버그 실행, `swift run`과 `--dev` 빌드에는 센서 기록 도구가 포함됩니다. 실기기 확인에는 위 일반 빌드를 사용하고 기록 도구를 켜지 마세요.

## 5. 다른 Mac과 작업 이어가기

기본 브랜치는 `main`입니다. 새로운 복제본에서는 아래 설정을 한 번만 실행하면 원본과 비교하기 쉽습니다. 이미 `upstream`이 있으면 먼저 주소가 맞는지 확인하세요.

```sh
git remote get-url origin
git config --local remote.pushDefault origin
git remote add upstream https://github.com/callbacked/kinesis.git
git remote set-url --push upstream DISABLED
git fetch upstream
```

기존 복제본에서는 작업 전 `git status -sb`로 남은 변경을 확인하고 깨끗한 `main`에서 `git pull --ff-only origin main`으로 동기화합니다. 원본 변경은 별도로 검토합니다.

푸시하려면 쓰기 권한이 있는 GitHub 계정으로 인증합니다. 첫 커밋 전 `git var GIT_AUTHOR_IDENT`와 `git var GIT_COMMITTER_IDENT`를 로컬에서 확인하세요. 공개용 이름과 GitHub 설정의 비공개 이메일 주소(noreply)를 쓰려면 `git config --local --edit`에서 `user.name`과 `user.email`을 설정합니다. 인증 토큰이나 개인 키를 원격 주소에 넣지 마세요.

[작업 지침](../AGENTS.md)에 따라 테스트하고 `git diff --cached`로 공개할 내용을 확인한 뒤 작업 브랜치를 `origin`에 푸시합니다. 다른 Mac에서는 해당 브랜치를 가져오면 됩니다. 로컬 서명 파일, 키체인, 개인 학습 패턴, 센서 기록과 빌드 폴더는 공유하지 않습니다.
